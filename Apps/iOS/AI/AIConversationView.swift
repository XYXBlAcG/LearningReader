import SwiftUI
import UIKit
import AICore

struct AIHost: ViewModifier {
    @ObservedObject var interaction: AIInteraction
    var onOpenSource: ((StudySource) -> Void)? = nil
    @EnvironmentObject private var workspace: AIWorkspace
    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get:{interaction.invocation},set:{value in
                if value == nil, interaction.invocation?.conversation == nil { interaction.invocation?.cancel() }
                interaction.invocation=value
            })) { invocation in
                AIInvocationView(invocation: invocation, onOpenSource: onOpenSource.map { handler in
                    { source in
                        interaction.invocation = nil
                        handler(source)
                    }
                })
                    .presentationDragIndicator(.visible)
            }
            .modifier(AIPhotoHost(source: $interaction.media) { interaction.explain($0, workspace: workspace) })
            .sheet(isPresented: $interaction.showSettings) { AISettingsView() }
    }
}

struct AIConversationView: View {
    @ObservedObject var session: AIConversation
    var onHandoffToAgent: ((String) -> Void)? = nil

    var body: some View {
        HomeAIView(context: nil, presentedSession: session, onHandoffToAgent: onHandoffToAgent)
    }
}
