import SwiftUI

enum HomeModule: String, CaseIterable, Codable, Identifiable {
    case classroom, askAI, continueLearning, review, chapters, dailyReading
    var id: String { rawValue }
    var title: String {
        switch self {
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
        case .classroom: return "pencil.and.list.clipboard"
        case .askAI: return "sparkles"
        case .continueLearning: return "book"
        case .review: return "star"
        case .chapters: return "calendar.badge.clock"
        case .dailyReading: return "clock"
        }
    }
}

struct HomeLayout: Codable {
    static let defaultOrder: [HomeModule] = [.classroom, .askAI, .continueLearning, .review, .chapters, .dailyReading]
    var order: [HomeModule] = defaultOrder
    var hidden: Set<HomeModule> = []
    var showCalendar = true
}

@MainActor
final class HomeLayoutStore: ObservableObject {
    @Published private(set) var layout: HomeLayout
    private let key = "homeLayout"

    init() {
        if let data = UserDefaults.standard.data(forKey: key), let value = try? JSONDecoder().decode(HomeLayout.self, from: data) {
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

    func setCalendarVisible(_ visible: Bool) {
        layout.showCalendar = visible
        save()
    }

    func reset() {
        layout = HomeLayout()
        save()
    }

    private func normalize() {
        var seen = Set<HomeModule>()
        layout.order = layout.order.filter { seen.insert($0).inserted }
        for module in HomeLayout.defaultOrder where !seen.contains(module) { layout.order.append(module) }
        layout.hidden = layout.hidden.filter { HomeModule.allCases.contains($0) }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(layout) { UserDefaults.standard.set(data, forKey: key) }
    }
}

struct HomeLayoutSettingsView: View {
    @ObservedObject var layout: HomeLayoutStore

    var body: some View {
        List {
            Section {
                Toggle("显示日期与周历", isOn: Binding(get: { layout.layout.showCalendar }, set: { layout.setCalendarVisible($0) }))
            }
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
