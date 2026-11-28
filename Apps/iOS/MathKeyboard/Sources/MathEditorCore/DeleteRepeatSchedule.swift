import Foundation

public enum DeleteRepeatSchedule {
    public static let initialDelay: TimeInterval = 0.45
    public static let firstRepeatCount = 10
    public static let secondRepeatCount = 20

    public static func interval(after repetitions: Int) -> TimeInterval {
        switch repetitions {
        case ..<firstRepeatCount:
            return 0.09
        case ..<secondRepeatCount:
            return 0.06
        default:
            return 0.04
        }
    }
}
