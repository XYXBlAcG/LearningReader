import XCTest
@testable import MathEditorCore

final class DeleteRepeatScheduleTests: XCTestCase {
    func testInitialDelayBeforeRepeating() {
        XCTAssertEqual(DeleteRepeatSchedule.initialDelay, 0.45, accuracy: 0.001)
    }

    func testIntervalDoesNotIncreaseWithRepetitions() {
        var previous = DeleteRepeatSchedule.interval(after: 0)
        for repetitions in 1...40 {
            let interval = DeleteRepeatSchedule.interval(after: repetitions)
            XCTAssertLessThanOrEqual(interval, previous)
            previous = interval
        }
    }

    func testFirstRepeatIsSlowerThanAccelerationPhase() {
        XCTAssertGreaterThan(
            DeleteRepeatSchedule.interval(after: 0),
            DeleteRepeatSchedule.interval(after: DeleteRepeatSchedule.secondRepeatCount)
        )
    }

    func testAccelerationIsBounded() {
        XCTAssertGreaterThan(DeleteRepeatSchedule.interval(after: 100), 0.02)
        XCTAssertLessThan(DeleteRepeatSchedule.interval(after: 0), DeleteRepeatSchedule.initialDelay)
    }
}
