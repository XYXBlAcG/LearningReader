import SwiftUI
import LearningCore

struct TermLookupSection: Identifiable, Hashable, Sendable {
    let id: String
    let heading: String?
    let markdown: String
}

struct TermLookupItem: Identifiable, Hashable, Sendable {
    enum Kind: String, Hashable, Sendable {
        case glossary
        case vocabulary
    }

    let id: String
    let sourceID: String
    let kind: Kind
    let title: String
    let subtitle: String?
    let sections: [TermLookupSection]
    let relatedIDs: [String]
    let notes: [CourseGlossaryCatalog.Term.Note]

    init(glossaryTerm term: CourseGlossaryCatalog.Term) {
        id = "glossary:" + term.id
        sourceID = term.id
        kind = .glossary
        title = term.term
        subtitle = term.subject
        sections = [TermLookupSection(id: "body", heading: nil, markdown: term.body)]
        relatedIDs = term.related
        notes = term.notes
    }

    init(vocabulary entry: CourseVocabularyCatalog.Entry) {
        id = "vocabulary:" + entry.id
        sourceID = entry.id
        kind = .vocabulary
        title = entry.term
        subtitle = nil
        var sections = [TermLookupSection(id: "meaning", heading: "释义", markdown: entry.meaning)]
        let usage = entry.usage.trimmingCharacters(in: .whitespacesAndNewlines)
        if !usage.isEmpty {
            sections.append(TermLookupSection(id: "usage", heading: "用法", markdown: entry.usage))
        }
        self.sections = sections
        relatedIDs = []
        notes = []
    }
}

struct TermLookupDrawer<MarkdownContent: View, Footer: View>: View {
    let item: TermLookupItem
    let relatedItems: [TermLookupItem]
    let onSelectRelated: ((TermLookupItem) -> Void)?
    let onOpenNote: ((ReaderDocumentTarget) -> Void)?
    let onBack: (() -> Void)?
    let onClose: (() -> Void)?
    let markdown: (String) -> MarkdownContent
    let footer: () -> Footer

    init(item: TermLookupItem,
         relatedItems: [TermLookupItem] = [],
         onSelectRelated: ((TermLookupItem) -> Void)? = nil,
         onOpenNote: ((ReaderDocumentTarget) -> Void)? = nil,
         onBack: (() -> Void)? = nil,
         onClose: (() -> Void)? = nil,
         @ViewBuilder markdown: @escaping (String) -> MarkdownContent,
         @ViewBuilder footer: @escaping () -> Footer) {
        self.item = item
        self.relatedItems = relatedItems
        self.onSelectRelated = onSelectRelated
        self.onOpenNote = onOpenNote
        self.onBack = onBack
        self.onClose = onClose
        self.markdown = markdown
        self.footer = footer
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle()
                .fill(StudyAppearance.separator)
                .frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ForEach(item.sections) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            if let heading = section.heading {
                                Text(heading)
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .accessibilityAddTraits(.isHeader)
                            }
                            markdown(section.markdown)
                        }
                    }
                    if !relatedItems.isEmpty, let onSelectRelated {
                        lookupLinks(title: "相关术语") {
                            ForEach(relatedItems) { related in
                                Button { onSelectRelated(related) } label: {
                                    linkRow(title: related.title, subtitle: related.subtitle)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    if !item.notes.isEmpty, let onOpenNote {
                        lookupLinks(title: "相关笔记") {
                            ForEach(Array(item.notes.enumerated()), id: \.offset) { _, note in
                                Button { onOpenNote(note.target) } label: {
                                    linkRow(title: note.label, subtitle: note.documentLabel)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            footer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(StudyAppearance.surface)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.medium))
                        .foregroundStyle(StudyAppearance.accentText)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle = item.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            if let onClose {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.06), in: Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
            }
        }
        .padding(.leading, onBack == nil ? 20 : 8)
        .padding(.trailing, onClose == nil ? 20 : 8)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private func lookupLinks<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private func linkRow(title: String, subtitle: String?) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(StudyAppearance.surfaceGrouped, in: RoundedRectangle(cornerRadius: StudyAppearance.radiusControl, style: .continuous))
        .contentShape(Rectangle())
    }
}
