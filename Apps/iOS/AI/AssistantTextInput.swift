import SwiftUI

struct AssistantTextInput: View {
    let title: String
    @Binding var text: String
    var lines = 1...5
    var capsule = false

    private var minHeight: CGFloat {
        if lines.upperBound <= 1 { return 48 }
        return lines.lowerBound >= 2 ? 80 : 52
    }

    var body: some View {
        let shape: AnyShape = capsule
            ? AnyShape(Capsule())
            : AnyShape(RoundedRectangle(cornerRadius: StudyAppearance.radiusInput, style: .continuous))
        TextField(title, text: $text, axis: .vertical)
            .textFieldStyle(.plain)
            .font(.body)
            .lineLimit(lines)
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(minHeight: minHeight, alignment: lines.lowerBound >= 2 ? .topLeading : .leading)
            .background(AppTheme.surface, in: shape)
            .overlay { shape.stroke(StudyAppearance.separator, lineWidth: 1) }
    }
}

struct AssistantSendMenuItem: Identifiable {
    let id = UUID()
    let title: String
    let systemImage: String
    var disabled = false
    let action: () -> Void
}

struct AssistantComposer<Leading: View>: View {
    let title: String
    @Binding var text: String
    var lines: ClosedRange<Int>
    var minHeight: CGFloat
    var sendLabel: String
    var canSend: Bool
    var sendDisabled: Bool
    var sending: Bool
    var focus: FocusState<Bool>.Binding?
    var sendMenuItems: [AssistantSendMenuItem]
    var onSubmit: () -> Void
    let leading: Leading
    @FocusState private var internalFocus: Bool

    init(title: String, text: Binding<String>, lines: ClosedRange<Int> = 1...6, minHeight: CGFloat = 76,
         sendLabel: String = "发送", canSend: Bool, sendDisabled: Bool = false, sending: Bool = false,
         focus: FocusState<Bool>.Binding? = nil, sendMenuItems: [AssistantSendMenuItem] = [],
         onSubmit: @escaping () -> Void = {},
         @ViewBuilder leading: () -> Leading) {
        self.title = title
        _text = text
        self.lines = lines
        self.minHeight = minHeight
        self.sendLabel = sendLabel
        self.canSend = canSend
        self.sendDisabled = sendDisabled
        self.sending = sending
        self.focus = focus
        self.sendMenuItems = sendMenuItems
        self.onSubmit = onSubmit
        self.leading = leading()
    }

    var body: some View {
        VStack(spacing: 0) {
            TextField(title, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.body)
                .lineLimit(lines)
                .focused(focus ?? $internalFocus)
                .submitLabel(.send)
                .onSubmit(onSubmit)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 6)
                .frame(minHeight: minHeight, alignment: .topLeading)
            HStack(spacing: 6) {
                leading
                Spacer(minLength: 0)
                if canSend {
                    AssistantSendButton(label: sendLabel, disabled: sendDisabled, busy: sending,
                                        menuItems: sendMenuItems, action: onSubmit)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(minHeight: 44)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
        }
        .animation(.snappy(duration: 0.2), value: canSend)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusInput, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: StudyAppearance.radiusInput, style: .continuous)
                .strokeBorder(StudyAppearance.separator, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.05), radius: 12, y: 4)
    }
}

extension AssistantComposer where Leading == EmptyView {
    init(title: String, text: Binding<String>, lines: ClosedRange<Int> = 1...6, minHeight: CGFloat = 76,
         sendLabel: String = "发送", canSend: Bool, sendDisabled: Bool = false, sending: Bool = false,
         focus: FocusState<Bool>.Binding? = nil, sendMenuItems: [AssistantSendMenuItem] = [],
         onSubmit: @escaping () -> Void = {}) {
        self.init(title: title, text: text, lines: lines, minHeight: minHeight, sendLabel: sendLabel,
                  canSend: canSend, sendDisabled: sendDisabled, sending: sending, focus: focus,
                  sendMenuItems: sendMenuItems, onSubmit: onSubmit, leading: { EmptyView() })
    }
}

struct AssistantSendButton: View {
    let label: String
    let disabled: Bool
    var busy = false
    var menuItems: [AssistantSendMenuItem] = []
    let action: () -> Void

    var body: some View {
        Button(action: action) { visual }
            .buttonStyle(.plain)
            .contextMenu {
                ForEach(menuItems) { item in
                    Button(item.title, systemImage: item.systemImage) { item.action() }
                        .disabled(item.disabled)
                }
            }
            .disabled(disabled)
            .accessibilityLabel(label)
    }

    private var visual: some View {
        ZStack {
            if busy {
                ProgressView()
                    .controlSize(.small)
                    .tint(AppTheme.primaryForeground)
            } else {
                Image(systemName: "arrow.up")
                    .font(.system(size: 17, weight: .semibold))
            }
        }
        .foregroundStyle(AppTheme.primaryForeground)
        .frame(width: 34, height: 34)
        .background(AppTheme.primaryFill, in: Circle())
        .opacity(disabled ? 0.4 : 1)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    }
}
