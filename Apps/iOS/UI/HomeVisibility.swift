import SwiftUI
import UIKit

enum HomeResumePreference: String, CaseIterable, Identifiable {
    case reading, review, vocabulary, recent
    var id: Self { self }
    var title: String {
        switch self {
        case .reading: "阅读"
        case .review: "题目复习"
        case .vocabulary: "英语词卡"
        case .recent: "最近使用"
        }
    }
}

struct HomeVisibility: DynamicProperty {
    static let lastActivityKey = "homeLastActivity"
    @AppStorage("homeHiddenEntries") private var storage = Data()
    @AppStorage("homeResumePreference") var preference = HomeResumePreference.reading
    @AppStorage(Self.lastActivityKey) var lastActivity = HomeResumePreference.reading

    var resume: HomeResumePreference { preference == .recent ? lastActivity : preference }
    var hidden: [String: String] { (try? JSONDecoder().decode([String: String].self, from: storage)) ?? [:] }

    func shows(_ id: String) -> Bool { hidden[id] == nil }

    func hide(_ id: String, title: String) {
        var entries = hidden
        entries[id] = title
        storage = (try? JSONEncoder().encode(entries)) ?? storage
    }

    func restore(_ id: String) {
        var entries = hidden
        entries.removeValue(forKey: id)
        storage = (try? JSONEncoder().encode(entries)) ?? storage
    }
}

private struct HomeHideSwipe: UIGestureRecognizerRepresentable {
    let hide: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UISwipeGestureRecognizer {
        let gesture = UISwipeGestureRecognizer()
        gesture.direction = .left
        gesture.cancelsTouchesInView = false
        return gesture
    }

    func handleUIGestureRecognizerAction(_ recognizer: UISwipeGestureRecognizer, context: Context) {
        if recognizer.state == .ended { hide() }
    }
}

extension View {
    func homeHideAction(_ hide: @escaping () -> Void) -> some View {
        gesture(HomeHideSwipe(hide: hide))
            .contextMenu { Button("从首页隐藏", systemImage: "eye.slash", action: hide) }
            .accessibilityAction(named: "从首页隐藏", hide)
    }
}
