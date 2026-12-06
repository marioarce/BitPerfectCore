import XCTest
@testable import BitPerfectCore

final class RatePolicyTests: XCTestCase {

    private let cxa81USB: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000]
    private let optical: [Double] = [32_000, 44_100, 48_000, 88_200, 96_000]
    private let macBookSpeakers: [Double] = [44_100, 48_000, 88_200, 96_000]

    // MARK: - Native rate

    func testNativeRateIsUsedEvenWhenTheOutputGoesHigher() {
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 192_000, supportedRates: cxa81USB), 192_000)
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 48_000, supportedRates: cxa81USB), 48_000)
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 44_100, supportedRates: cxa81USB), 44_100)
    }

    func testNativeRateMatchesWithinTolerance() {
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 44_100, supportedRates: [44_099.99, 48_000]), 44_099.99)
    }

    // MARK: - Forced downsampling

    func testOpticalLinkForcesExactHalf() {
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 192_000, supportedRates: optical), 96_000)
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 176_400, supportedRates: optical), 88_200)
    }

    func testSameFamilyIsPreferredOverAHigherRateOfTheOtherFamily() {
        // 96 kHz is higher, but 88.2 kHz divides 352.8 kHz exactly (4:1).
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 352_800, supportedRates: optical), 88_200)
    }

    func testHighestLowerRateWhenNoExactDivisorExists() {
        // 44.1 kHz does not divide 96 kHz, but it is the only rate below it.
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 96_000, supportedRates: [44_100, 192_000]), 44_100)
        // 88.2 kHz does not divide 192 kHz and 96 kHz is missing: the highest lower rate wins.
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 192_000, supportedRates: [44_100, 88_200]), 88_200)
    }

    func testNeverUpsamplesWhenALowerRateExists() {
        // The old "closest rate" logic chose 96 kHz (upsampling) for 88.2 kHz.
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 88_200, supportedRates: [44_100, 48_000, 96_000]), 44_100)
    }

    func testMacBookSpeakersCase() {
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 192_000, supportedRates: macBookSpeakers), 96_000)
    }

    // MARK: - Limits

    func testConfiguredMaximumIsRespected() {
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 192_000, supportedRates: cxa81USB, maxRate: 96_000), 96_000)
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 176_400, supportedRates: cxa81USB, maxRate: 96_000), 88_200)
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 44_100, supportedRates: cxa81USB, maxRate: 48_000), 44_100)
    }

    // MARK: - Forced upsampling and no rates

    func testUpsamplesOnlyWhenNothingAtOrBelowExists() {
        XCTAssertEqual(RatePolicy.targetRate(fileRate: 44_100, supportedRates: [48_000, 96_000]), 48_000)
    }

    func testNoUsableRateReturnsNil() {
        XCTAssertNil(RatePolicy.targetRate(fileRate: 44_100, supportedRates: []))
        XCTAssertNil(RatePolicy.targetRate(fileRate: 44_100, supportedRates: [96_000], maxRate: 48_000))
    }
}
