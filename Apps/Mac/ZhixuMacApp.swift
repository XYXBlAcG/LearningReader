import SwiftUI
import LearningCore

@main
struct ZhixuMacApp: App {
    @StateObject private var model: ReaderModel
    @StateObject private var service: MacAIService
    @StateObject private var annotations: AnnotationWorkspace
    @StateObject private var relay: MacRelayService

    @MainActor
    init() {
        let service = MacAIService()
        _model = StateObject(wrappedValue: ReaderModel())
        _service = StateObject(wrappedValue: service)
        _annotations = StateObject(wrappedValue: AnnotationWorkspace())
        _relay = StateObject(wrappedValue: MacRelayService(ai: service))
    }

    var body: some Scene {
        Window("知序", id: "main") {
            MacRootView(model: model, ai: service, annotations: annotations)
                .environmentObject(relay)
                .frame(minWidth: 960, minHeight: 620)
        }
        .defaultSize(width: 1280, height: 840)
        .windowResizability(.contentMinSize)
        .commands {
            MacReaderCommands()
            SidebarCommands()
        }

        Settings {
            MacSettingsView(service: service, model: model, relay: relay)
                .frame(width: 560, height: 480)
        }
    }
}
