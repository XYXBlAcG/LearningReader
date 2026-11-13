import SwiftUI

enum HomeModule: String, CaseIterable, Codable, Identifiable {
    case evidence, classroom, askAI, continueLearning, review, chapters, dailyReading
    var id: String { rawValue }
    var title: String {
        switch self {
        case .evidence: return "学习证据"
        case .classroom: return "课堂记录"
        case .askAI: return "问 AI"
        case .continueLearning: return "继续学习"
        case .review: return "今日复习"
        case .chapters: return "待回顾章节"
        case .dailyReading: return "当日阅读"
        }
    }
    var symbol: String {
        switch self {
        case .evidence: return "chart.bar"
        case .classroom: return "pencil.and.list.clipboard"
        case .askAI: return "sparkles"
        case .continueLearning: return "book"
        case .review: return "star"
        case .chapters: return "clock.arrow.circlepath"
        case .dailyReading: return "clock"
        }
    }
}

struct HomeLayout: Codable {
    static let defaultOrder: [HomeModule] = [.evidence, .classroom, .continueLearning, .review, .chapters, .dailyReading]
    var order: [HomeModule] = defaultOrder
    var hidden: Set<HomeModule> = []
}

@MainActor
final class HomeLayoutStore: ObservableObject {
    @Published private(set) var layout: HomeLayout
    private let key = "homeLayout"
    private let defaults:UserDefaults

    init(defaults:UserDefaults = .standard) {
        self.defaults=defaults
        if let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(HomeLayout.self, from: data) {
            layout = value
        } else {
            layout = HomeLayout()
        }
        normalize()
    }

    var visibleModules: [HomeModule] { layout.order.filter { !layout.hidden.contains($0) } }

    func setVisible(_ module: HomeModule, _ visible: Bool) {
        if visible { layout.hidden.remove(module) } else { layout.hidden.insert(module) }
        save()
    }

    func move(from source: IndexSet, to destination: Int) {
        layout.order.move(fromOffsets: source, toOffset: destination)
        save()
    }

    func reset() {
        layout = HomeLayout()
        save()
    }

    private func normalize() {
        layout.order.removeAll { $0 == .askAI }
        layout.hidden.remove(.askAI)
        if !layout.order.contains(.evidence){layout.order.insert(.evidence,at:0)}
        var seen = Set<HomeModule>()
        layout.order = layout.order.filter { seen.insert($0).inserted }
        for module in HomeLayout.defaultOrder where !seen.contains(module) { layout.order.append(module) }
        layout.hidden = layout.hidden.filter { HomeModule.allCases.contains($0) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: key) }
    }
}

struct HomeLayoutSettingsView: View {
    @ObservedObject var layout: HomeLayoutStore

    var body: some View {
        List {
            Section("模块顺序与显示") {
                ForEach(layout.layout.order) { module in
                    HStack {
                        Label(module.title, systemImage: module.symbol)
                        Spacer()
                        Toggle("", isOn: Binding(get: { !layout.layout.hidden.contains(module) }, set: { layout.setVisible(module, $0) }))
                            .labelsHidden()
                    }
                }
                .onMove { layout.move(from: $0, to: $1) }
            }
            Section {
                Button("恢复默认顺序") { layout.reset() }
            }
        }
        .environment(\.editMode, .constant(.active))
        .navigationTitle("首页模块")
    }
}
