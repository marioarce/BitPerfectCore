import XCTest
@testable import BitPerfectCore

final class RingBufferTests: XCTestCase {

    func testWriteThenReadReturnsTheSameBytes() throws {
        let ring = try XCTUnwrap(RingBuffer(capacity: 16))
        let input: [UInt8] = Array(1...10)
        XCTAssertEqual(input.withUnsafeBytes { ring.write($0.baseAddress!, count: $0.count) }, 10)
        XCTAssertEqual(ring.readable, 10)
        XCTAssertEqual(ring.writable, 6)

        var output = [UInt8](repeating: 0, count: 10)
        XCTAssertEqual(output.withUnsafeMutableBytes { ring.read(into: $0.baseAddress!, count: $0.count) }, 10)
        XCTAssertEqual(output, input)
        XCTAssertEqual(ring.readable, 0)
    }

    func testWritesStopWhenFullAndReadsStopWhenEmpty() throws {
        let ring = try XCTUnwrap(RingBuffer(capacity: 8))
        let input = [UInt8](repeating: 7, count: 12)
        XCTAssertEqual(input.withUnsafeBytes { ring.write($0.baseAddress!, count: $0.count) }, 8)

        var output = [UInt8](repeating: 0, count: 12)
        XCTAssertEqual(output.withUnsafeMutableBytes { ring.read(into: $0.baseAddress!, count: $0.count) }, 8)
        XCTAssertEqual(output.withUnsafeMutableBytes { ring.read(into: $0.baseAddress!, count: $0.count) }, 0)
    }

    func testDataWrapsAroundTheEnd() throws {
        let ring = try XCTUnwrap(RingBuffer(capacity: 8))
        var scratch = [UInt8](repeating: 0, count: 8)
        let first: [UInt8] = [1, 2, 3, 4, 5, 6]
        _ = first.withUnsafeBytes { ring.write($0.baseAddress!, count: $0.count) }
        _ = scratch.withUnsafeMutableBytes { ring.read(into: $0.baseAddress!, count: 6) }

        let second: [UInt8] = [10, 11, 12, 13, 14]
        XCTAssertEqual(second.withUnsafeBytes { ring.write($0.baseAddress!, count: $0.count) }, 5)
        var output = [UInt8](repeating: 0, count: 5)
        XCTAssertEqual(output.withUnsafeMutableBytes { ring.read(into: $0.baseAddress!, count: $0.count) }, 5)
        XCTAssertEqual(output, second)
    }

    func testResetEmptiesTheBuffer() throws {
        let ring = try XCTUnwrap(RingBuffer(capacity: 8))
        let input: [UInt8] = [1, 2, 3]
        _ = input.withUnsafeBytes { ring.write($0.baseAddress!, count: $0.count) }
        ring.reset()
        XCTAssertEqual(ring.readable, 0)
        XCTAssertEqual(ring.writable, 8)
    }

    /// One writer thread and one reader thread move a long counting sequence through a
    /// small buffer; every value must arrive once and in order.
    func testConcurrentWriterAndReaderKeepTheOrder() throws {
        let ring = try XCTUnwrap(RingBuffer(capacity: 4 * 1_000 + 3))
        let total: UInt32 = 2_000_000

        let writer = Thread {
            var next: UInt32 = 0
            var chunk = [UInt32](repeating: 0, count: 257)
            while next < total {
                let count = Int(min(UInt32(1 + next % 257), total - next))
                for index in 0..<count { chunk[index] = next + UInt32(index) }
                chunk.withUnsafeBytes { raw in
                    var done = 0
                    let bytes = count * 4
                    while done < bytes {
                        done += ring.write(raw.baseAddress! + done, count: bytes - done)
                    }
                }
                next += UInt32(count)
            }
        }
        writer.start()

        var expected: UInt32 = 0
        var pending = [UInt8](repeating: 0, count: 4 * 300)
        var pendingCount = 0
        let deadline = Date().addingTimeInterval(30)
        while expected < total && Date() < deadline {
            let got = pending.withUnsafeMutableBytes { raw in
                ring.read(into: raw.baseAddress! + pendingCount, count: raw.count - pendingCount)
            }
            pendingCount += got
            let items = pendingCount / 4
            for index in 0..<items {
                let value = pending.withUnsafeBytes { $0.load(fromByteOffset: index * 4, as: UInt32.self) }
                guard value == expected else {
                    return XCTFail("value \(value) arrived where \(expected) was expected")
                }
                expected += 1
            }
            let consumed = items * 4
            if consumed > 0 {
                pending.replaceSubrange(0..<(pendingCount - consumed), with: pending[consumed..<pendingCount])
                pendingCount -= consumed
            }
        }
        XCTAssertEqual(expected, total)
    }

    func testAtomicCounter() {
        let counter = AtomicInt64(5)
        XCTAssertEqual(counter.add(3), 8)
        counter.value = -1
        XCTAssertEqual(counter.value, -1)
    }
}
