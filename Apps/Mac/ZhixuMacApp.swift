import SwiftUI
import AICore
import LearningCore

@main
struct ZhixuMacApp: App {
    @StateObject private var model: ReaderModel
    @StateObject private var service: MacAIService
    @StateObject private var annotations: AnnotationWorkspace
    @StateObject private var relay: MacRelayService
    @StateObject private var personalSync: MacPersonalSyncService
    @AppStorage(LearnerProfileSetup.completionKey) private var profileOnboarded = false

    @MainActor
    init() {
        let service = MacAIService()
        let annotations = AnnotationWorkspace()
        _model = StateObject(wrappedValue: ReaderModel())
        _service = StateObject(wrappedValue: service)
        _annotations = StateObject(wrappedValue: annotations)
        _relay = StateObject(wrappedValue: MacRelayService(ai: service))
        _personalSync = StateObject(wrappedValue: MacPersonalSyncService(annotations: annotations, ai: service))
    }

    var body: some Scene {
        Window("知序", id: "main") {
            Group {
                if profileOnboarded || service.learningMemory.hasProfile {
                    MacRootView(model: model, ai: service, annotations: annotations)
                        .environmentObject(relay)
                        .environmentObject(personalSync)
                        .frame(minWidth: 960, minHeight: 620)
                } else {
                    MacLearnerProfileOnboardingView(service: service) { profileOnboarded = true }
                        .frame(minWidth: 960, minHeight: 620)
                }
            }
        }
        .defaultSize(width: 1120, height: 704)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            MacReaderCommands()
            SidebarCommands()
        }

        Settings {
            MacSettingsView(service: service, model: model, relay: relay, personalSync: personalSync)
                .frame(width: 600, height: 540)
        }
    }
}
