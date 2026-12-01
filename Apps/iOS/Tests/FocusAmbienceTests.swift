import XCTest
@testable import LearningReader

final class FocusAmbienceTests: XCTestCase {
    func testSilentSoundProducesNoSamples() {
        XCTAssertEqual(FocusAmbience.samples(.none, count: 128).count, 0)
    }

    func testGeneratedNoiseIsBoundedAndAudible() {
        for sound in [FocusAmbienceSound.brown, .rain] {
            let samples = FocusAmbience.samples(sound, count: 4_410)
            XCTAssertEqual(samples.count, 4_410)
            XCTAssertTrue(samples.allSatisfy { $0.isFinite && $0 >= -1 && $0 <= 1 })
            let rms = sqrt(samples.reduce(0) { $0 + Double($1 * $1) } / Double(samples.count))
            XCTAssertGreaterThan(rms, 0.01)
        }
    }

    func testNoiseIsDeterministicForASeed() {
        let first = FocusAmbience.samples(.brown, count: 256, seed: 42)
        let second = FocusAmbience.samples(.brown, count: 256, seed: 42)
        XCTAssertEqual(first, second)
        XCTAssertNotEqual(first, FocusAmbience.samples(.brown, count: 256, seed: 43))
    }

    func testSoundTitlesAndCases() {
        XCTAssertEqual(FocusAmbienceSound.allCases.map(\.title), ["无", "棕噪音", "雨声"])
        XCTAssertEqual(FocusAmbienceSound(rawValue: "rain"), .rain)
    }
}
