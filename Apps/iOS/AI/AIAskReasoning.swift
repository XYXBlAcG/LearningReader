import Foundation
import AICore

enum AIAskReasoning: String, CaseIterable, Identifiable {
    case service, none, minimal, low, medium, high, xhigh, max

    static let storageKey = "aiAskReasoning"
    static let explicitKey = "aiAskReasoningExplicit"
    static var defaultSelection: Self { .max }

    var id: Self { self }

    var effort: AIReasoningEffort? {
        switch self {
        case .service: nil
        default: AIReasoningEffort(rawValue: rawValue)
        }
    }

    var title: String {
        switch self {
        case .service: "跟随服务"
        case .none: "关闭"
        case .minimal: "最低"
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        case .xhigh: "很高"
        case .max: "最高"
        }
    }

    func reasoning(for profile: AIProfile?) -> AIReasoning? {
        guard let effort else { return nil }
        let mode = profile?.reasoning?.mode ?? .effort
        return AIReasoning(mode: mode == .budget ? .effort : mode, effort: effort)
    }

    static func options(for profile: AIProfile?) -> [Self] {
        guard let profile else { return [.service] + AIReasoningEffort.allCases.compactMap { Self(rawValue: $0.rawValue) } }
        let mode = profile.reasoning?.mode ?? .effort
        return [.service] + AIReasoning(mode: mode == .budget ? .effort : mode).efforts(for: profile.api)
            .compactMap { Self(rawValue: $0.rawValue) }
    }

    static func resolved(rawValue: String, for profile: AIProfile?) -> Self {
        let requested = Self(rawValue: rawValue) ?? defaultSelection
        let available = options(for: profile)
        if available.contains(requested) { return requested }
        guard let requestedEffort = requested.effort else { return .service }
        let efforts = AIReasoningEffort.allCases
        let target = efforts.firstIndex(of: requestedEffort) ?? 0
        let ranked: [(option: Self, distance: Int)] = available.compactMap { option in
            guard let effort = option.effort, let index = efforts.firstIndex(of: effort) else { return nil }
            return (option, abs(index - target))
        }
        return ranked.min { $0.distance < $1.distance }?.option ?? .service
    }
}
