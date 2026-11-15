import SwiftUI
import UIKit
import AICore

struct AIHost: ViewModifier {
    @ObservedObject var interaction: AIInteraction
    @EnvironmentObject private var workspace: AIWorkspace
    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get:{interaction.invocation},set:{value in
                if value == nil { interaction.invocation?.cancel() }
                interaction.invocation=value
            })) { invocation in
                AIInvocationView(invocation:invocation,onMaterial:{interaction.explain($0,workspace:workspace)})
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            }
            .modifier(AIPhotoHost(source: $interaction.media) { interaction.explain($0, workspace: workspace) })
            .sheet(isPresented: $interaction.showSettings) { AISettingsView() }
    }
}

struct AIConversationView: View {
    @ObservedObject var session: AIConversation
    let onMaterial: (AIMaterial) -> Void
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var library:StudyWorkspace
    @EnvironmentObject private var toast:ToastCenter
    @Environment(\.scenePhase) private var phase
    @State private var question = ""
    @State private var media: AIImageSource?
    @State private var renderingIssue: String?
    @State private var generatingStudyItems=false
    @State private var generatedStudyItems:[AIStudyItemDraft]?
    @State private var studyItemIssue:String?
    @State private var runStartedAt: Date?

    private var saved:Bool {library.records.contains(where:{$0.id==session.id})}

    var body: some View {
        NavigationStack {
            VStack(spacing:0) {
                header
                sourceRow
                StudyComparisonView(question:session.record.question,image:session.record.initial.image) {
                    MarkdownContentView(markdown:transcript,followsOutput:true,onIssue:{renderingIssue=$0})
                }
                .background(Color(uiColor:.systemBackground))
                .clipShape(RoundedRectangle(cornerRadius:24,style:.continuous))
                .overlay {
                    RoundedRectangle(cornerRadius:24,style:.continuous)
                        .strokeBorder(Color.primary.opacity(0.06),lineWidth:1)
                }
                .padding(.horizontal,12)
                .padding(.top,4)
                statusArea
                composer
            }
            .background(AppTheme.pageBackground)
            .navigationTitle(session.actionTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(AppTheme.pageBackground,for:.navigationBar)
            .toolbarBackground(.visible,for:.navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { session.stop(); dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button("保存到本地",systemImage:"square.and.arrow.down"){save()}.disabled(!session.record.hasAnswer)
                        Button("复制回答", systemImage: QuestionActionIcon.copy.symbol) { UIPasteboard.general.string = session.answer;toast.show("已复制回答",icon:QuestionActionIcon.copy.symbol) }.disabled(session.answer.isEmpty)
                        Button("重新讲解", systemImage: "arrow.clockwise") { session.retry() }.disabled(session.running)
                        Button("生成闪卡与题目", systemImage: "rectangle.stack.badge.plus") { generateStudyItems() }
                            .disabled(session.running || session.answer.isEmpty || generatingStudyItems)
                        Button("拍照提问", systemImage: "camera") { session.stop(); media = .camera }
                        Button("选择图片", systemImage: "photo") { session.stop(); media = .library }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .dismissKeyboardToolbar()
            .modifier(AIPhotoHost(source: $media, onMaterial: onMaterial))
            .sheet(isPresented: Binding(get: { generatedStudyItems != nil }, set: { if !$0 { generatedStudyItems = nil } })) {
                if let generatedStudyItems { GeneratedStudyItemsView(items: generatedStudyItems, source: session.record.source) }
            }
            .onDisappear { session.stop();library.flush(session.id) }
            .onChange(of:phase){ if phase != .active {library.flush(session.id)} }
            .onChange(of: session.running) { _, running in runStartedAt = running ? Date() : nil }
            .onAppear { if session.running, runStartedAt == nil { runStartedAt = Date() } }
        }
    }

    private var header:some View {
        HStack(spacing:8) {
            Image(systemName:"sparkles").font(.caption).foregroundStyle(AppTheme.accent)
            Text(session.title).font(.subheadline.weight(.medium)).lineLimit(1)
            Spacer(minLength:0)
            Text(session.profile.model).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(.horizontal,16)
        .padding(.vertical,8)
    }

    @ViewBuilder private var sourceRow:some View {
        if let source=session.record.source,!source.path.isEmpty {
            HStack(spacing:6) {
                Image(systemName:"doc.text").font(.caption2)
                Text(source.path).lineLimit(1)
                if !source.anchor.isEmpty {Text("· 选段").lineLimit(1)}
                Spacer(minLength:0)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal,16)
            .padding(.bottom,6)
        }
    }

    private var statusArea:some View {
        VStack(alignment:.leading,spacing:8) {
            saveRow
            if !session.citations.isEmpty {
                VStack(alignment:.leading,spacing:4) {
                    Text("来源").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(session.citations) { source in
                        Button {
                            UIPasteboard.general.string=[source.path,source.title].filter{!$0.isEmpty}.joined(separator:"\n")
                            toast.show("已复制来源",icon:QuestionActionIcon.copy.symbol)
                        } label: {
                            HStack(spacing:6) {
                                Text("[\(source.id)]").font(.caption2.monospaced())
                                Text(source.title).font(.caption2).lineLimit(1)
                                if !source.path.isEmpty {Text(source.path).font(.caption2).foregroundStyle(.secondary).lineLimit(1)}
                                Spacer(minLength:0)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(12)
                .background(Color.primary.opacity(0.035),in:RoundedRectangle(cornerRadius:16,style:.continuous))
            }
            if session.canContinueHint {
                HStack(alignment:.center,spacing:10) {
                    Image(systemName:"lightbulb").font(.caption).foregroundStyle(AppTheme.accent)
                    Text("先想一遍，再展开完整讲解").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                    Button("继续完整讲解"){session.continueExplanation()}
                        .buttonStyle(.borderedProminent).controlSize(.small)
                }
                .padding(12)
                .background(AppTheme.accent.opacity(0.08),in:RoundedRectangle(cornerRadius:16,style:.continuous))
            }
            if let issue=library.issue {
                messageRow(issue,icon:"internaldrive",tint:.orange,retry:session.record.hasAnswer ? {library.save(session.record)} : nil)
            }
            if session.running {
                AIProgressRow(startedAt: runStartedAt, thinking: session.thinking, answerEmpty: session.answer.isEmpty, thoughtCompleted: session.thoughtCompleted, onStop: { session.stop() })
            }
            if !session.running && session.thoughtCompleted {
                HStack(spacing:6) {
                    Image(systemName:"checkmark.circle.fill").font(.caption).foregroundStyle(AppTheme.accent)
                    Text("思考已完成").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                }
            }
            if generatingStudyItems {
                HStack(spacing:8) {
                    ProgressView().controlSize(.small)
                    Text("正在整理闪卡与题目…").font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength:0)
                }
            }
            if let studyItemIssue {
                messageRow(studyItemIssue,icon:"exclamationmark.triangle",tint:.orange,retry:{generateStudyItems()})
            }
            if let issue=session.issue {
                messageRow(issue,icon:"exclamationmark.triangle.fill",tint:.orange,retry:{session.retry()})
            }
            if let renderingIssue {
                messageRow(renderingIssue,icon:"exclamationmark.triangle",tint:.orange)
            }
        }
        .frame(maxWidth:.infinity,alignment:.leading)
        .padding(.horizontal,16)
        .padding(.vertical,10)
    }

    private var saveRow:some View {
        HStack(spacing:8) {
            Image(systemName:saved ? "checkmark.circle.fill" : "internaldrive")
                .font(.caption)
                .foregroundStyle(saved ? AppTheme.accent : Color.secondary)
            Text(library.saving.contains(session.id) ? "正在保存到本地" : saved ? "已保存到本地，后续追问自动更新" : "未保存到本地")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength:0)
            Button("保存"){save()}
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(!session.record.hasAnswer)
        }
    }

    private func messageRow(_ text:String,icon:String,tint:Color,retry:(()->Void)?=nil)->some View {
        HStack(alignment:.top,spacing:10) {
            Image(systemName:icon)
                .font(.caption)
                .foregroundStyle(tint)
                .padding(.top,2)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
                .frame(maxWidth:.infinity,alignment:.leading)
            if let retry {
                Button("重试",action:retry)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
        .padding(12)
        .background(tint.opacity(0.08),in:RoundedRectangle(cornerRadius:16,style:.continuous))
    }

    private var composer:some View {
        HStack(alignment:.bottom,spacing:10) {
            TextField("继续追问",text:$question,axis:.vertical)
                .lineLimit(1...4)
                .padding(.horizontal,14)
                .padding(.vertical,10)
                .background(Color.primary.opacity(0.05),in:RoundedRectangle(cornerRadius:20,style:.continuous))
            Button { session.followUp(question); if session.running { question = "" } } label: {
                Image(systemName:"arrow.up.circle.fill")
                    .font(.title2)
                    .foregroundStyle(AppTheme.accent)
            }
            .disabled(session.running || session.answer.isEmpty || question.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            .accessibilityLabel("发送追问")
        }
        .padding(.horizontal,16)
        .padding(.vertical,10)
    }

    private func save() {
        library.save(session.record)
        if library.issue == nil {toast.show("已保存到本地")}
    }

    private func generateStudyItems() {
        guard !generatingStudyItems else { return }
        generatingStudyItems = true
        studyItemIssue = nil
        Task { @MainActor in
            do {
                let raw = try await session.generateStudyItems()
                let sourceText = ([session.record.initial.text] + [session.transcript]).joined(separator: "\n")
                generatedStudyItems = try AIStudyItemValidator.parse(raw, sourceText: sourceText)
            } catch {
                studyItemIssue = error.localizedDescription
            }
            generatingStudyItems = false
        }
    }

    private var transcript: String {
        session.transcript
    }
}
