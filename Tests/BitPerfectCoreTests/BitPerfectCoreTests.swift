import XCTest
@testable import BitPerfectCore

final class BitPerfectCoreTests: XCTestCase {
    func testVersionExists() {
        XCTAssertFalse(BPCInfo.version.isEmpty)
    }
}
