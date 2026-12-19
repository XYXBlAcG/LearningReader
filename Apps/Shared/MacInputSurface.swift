#if os(macOS)
import SwiftUI
import AppKit

enum MacInputMetrics {
    static let cornerRadius: CGFloat = 8
    static let horizontalPadding: CGFloat = 10
    static let verticalPadding: CGFloat = 8
}

struct MacInputSurface: ViewModifier {
    var focused = false

    func body(content: Content) -> some View {
        content
            .background(StudyAppearance.surface, in: RoundedRectangle(cornerRadius: MacInputMetrics.cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: MacInputMetrics.cornerRadius, style: .continuous)
                    .strokeBorder(focused ? StudyAppearance.accentText.opacity(0.55) : StudyAppearance.separator,
                                  lineWidth: focused ? 1.2 : 1)
            }
    }
}

extension View {
    func macInputSurface(focused: Bool = false) -> some View {
        modifier(MacInputSurface(focused: focused))
    }
}

struct MacMultilineInput: View {
    let placeholder: String
    @Binding var text: String
    var minHeight: CGFloat = 120
    var maxHeight: CGFloat? = nil
    var font: Font = .callout
    var nsFont: NSFont = .preferredFont(forTextStyle: .body)
    var horizontalPadding: CGFloat = MacInputMetrics.horizontalPadding
    var verticalPadding: CGFloat = MacInputMetrics.verticalPadding
    var showsSurface = true
    var disabled = false
    var focus: Binding<Bool>? = nil
    var accessibilityLabel: String? = nil
    @State private var localFocused = false
    @State private var measuredWidth: CGFloat = 0

    private var resolvedHeight: CGFloat {
        let textWidth = max(1, measuredWidth - horizontalPadding * 2)
        let content = text.isEmpty ? "" : text + (text.hasSuffix("\n") ? " " : "")
        let textHeight = content.isEmpty ? 0 : ceil((content as NSString).boundingRect(
            with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: nsFont]
        ).height)
        let natural = max(minHeight, textHeight + verticalPadding * 2 + (text.isEmpty ? 0 : 2))
        if let maxHeight { return min(maxHeight, natural) }
        return natural
    }

    @ViewBuilder var body: some View {
        let active = focus?.wrappedValue ?? localFocused
        let field = ZStack(alignment: .topLeading) {
            if text.isEmpty {
                Text(placeholder)
                    .font(font)
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, horizontalPadding)
                    .padding(.vertical, verticalPadding)
                    .allowsHitTesting(false)
            }
            MacPlainTextEditor(text: $text, nsFont: nsFont, editable: !disabled,
                               focus: focus, onLocalFocusChange: { localFocused = $0 })
                .padding(.horizontal, horizontalPadding)
                .padding(.vertical, verticalPadding)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: resolvedHeight)
        .background(GeometryReader { proxy in
            Color.clear.preference(key: MacInputWidthKey.self, value: proxy.size.width)
        })
        .onPreferenceChange(MacInputWidthKey.self) { width in
            if width > 0, abs(width - measuredWidth) > 0.5 { measuredWidth = width }
        }
        if showsSurface {
            field
                .macInputSurface(focused: active)
                .accessibilityLabel(accessibilityLabel ?? placeholder)
        } else {
            field
                .accessibilityLabel(accessibilityLabel ?? placeholder)
        }
    }
}

private struct MacInputWidthKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        let next = nextValue()
        if next > 0 { value = next }
    }
}

private struct MacPlainTextEditor: NSViewRepresentable {
    @Binding var text: String
    var nsFont: NSFont
    var editable: Bool
    var focus: Binding<Bool>?
    var onLocalFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        guard let textView = scroll.documentView as? NSTextView else { return scroll }
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = nsFont
        textView.textColor = .labelColor
        textView.textContainerInset = .zero
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.isHorizontallyResizable = false
        textView.isVerticallyResizable = true
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text
        textView.isEditable = editable
        textView.isSelectable = editable
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let textView = scroll.documentView as? NSTextView else { return }
        if textView.font != nsFont { textView.font = nsFont }
        if textView.isEditable != editable {
            textView.isEditable = editable
            textView.isSelectable = editable
        }
        if textView.string != text {
            let range = textView.selectedRange()
            textView.string = text
            let length = (text as NSString).length
            let location = min(range.location, length)
            textView.setSelectedRange(NSRange(location: location, length: min(range.length, length - location)))
        }
        if let focus, focus.wrappedValue {
            context.coordinator.focusIfNeeded(textView)
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MacPlainTextEditor
        private var pendingFocus = false

        init(_ parent: MacPlainTextEditor) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string { parent.text = textView.string }
        }

        func textDidBeginEditing(_ notification: Notification) {
            parent.focus?.wrappedValue = true
            parent.onLocalFocusChange(true)
        }

        func textDidEndEditing(_ notification: Notification) {
            parent.focus?.wrappedValue = false
            parent.onLocalFocusChange(false)
        }

        func focusIfNeeded(_ textView: NSTextView) {
            guard textView.window?.firstResponder !== textView, !pendingFocus else { return }
            pendingFocus = true
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self else { return }
                self.pendingFocus = false
                guard let textView, let window = textView.window, window.firstResponder !== textView else { return }
                window.makeFirstResponder(textView)
            }
        }
    }
}
#endif
