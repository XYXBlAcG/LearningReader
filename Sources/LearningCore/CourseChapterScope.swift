import Foundation

public struct CourseChapterDocument: Hashable, Identifiable, Sendable {
    public let kind: DocumentKind
    public let path: String
    public var id: String { kind.rawValue + ":" + path }
    public init(kind: DocumentKind, path: String) {
        self.kind = kind
        self.path = path
    }
}

public struct CourseChapterScope: Equatable, Sendable {
    public let kind: DocumentKind
    public let title: String
    public let relativeFolder: String
    public let documents: [CourseChapterDocument]
    public let siblingDocuments: [CourseChapterDocument]
    public let isRootLevel: Bool
    public let labels: [String: String]

    public init?(manifest: CourseManifest, items: [CourseNavigationItem],
                 target: ReaderDocumentTarget? = nil, folder: String? = nil,
                 kind: DocumentKind? = nil, title: String? = nil) {
        let anchorKind = target?.kind ?? kind ?? .note
        let anchorPath = target?.path ?? folder ?? ""
        let folderMode = target == nil && folder != nil
        func rootLength(_ section: CourseSection) -> Int { section.path == "." ? 0 : section.path.count }
        func section(for kind: DocumentKind, path: String) -> CourseSection? {
            manifest.sections.filter { section in
                guard section.kind == kind else { return false }
                return section.path == "." || path == section.path || path.hasPrefix(section.path + "/")
            }.max { rootLength($0) < rootLength($1) }
        }
        guard let anchorSection = section(for: anchorKind, path: anchorPath) else { return nil }
        let anchorRelative: String
        if anchorSection.path == "." {
            anchorRelative = anchorPath
        } else if anchorPath == anchorSection.path {
            anchorRelative = ""
        } else {
            anchorRelative = String(anchorPath.dropFirst(anchorSection.path.count + 1))
        }
        let directory = folderMode ? anchorRelative : Self.directory(of: anchorRelative)
        let rootLevel = !folderMode && directory.isEmpty
        let anchorStem = Self.stem(of: anchorRelative)
        var collected: [CourseChapterDocument] = []
        var siblings: [CourseChapterDocument] = []
        var labels: [String: String] = [:]
        for item in items {
            guard let section = section(for: item.target.kind, path: item.target.path) else { continue }
            let relative: String
            if section.path == "." { relative = item.target.path }
            else if item.target.path == section.path { relative = "" }
            else { relative = String(item.target.path.dropFirst(section.path.count + 1)) }
            let itemDirectory = Self.directory(of: relative)
            let document = CourseChapterDocument(kind: item.target.kind, path: item.target.path)
            if rootLevel {
                let isAnchor = target.map { item.target.kind == $0.kind && item.target.path == $0.path } ?? false
                let isCounterpart = item.target.kind != anchorKind && itemDirectory.isEmpty
                    && Self.stem(of: relative) == anchorStem
                if isAnchor || isCounterpart {
                    if !collected.contains(document) { collected.append(document) }
                    labels[document.id] = item.label
                } else if section.path == anchorSection.path && itemDirectory.isEmpty {
                    if !siblings.contains(document) { siblings.append(document) }
                    labels[document.id] = item.label
                }
                continue
            }
            let matches = folderMode
                ? (directory.isEmpty ? true : itemDirectory == directory || itemDirectory.hasPrefix(directory + "/"))
                : itemDirectory == directory
            guard matches else { continue }
            if !collected.contains(document) { collected.append(document) }
            labels[document.id] = item.label
        }
        if let target, section(for: target.kind, path: target.path) != nil {
            let document = CourseChapterDocument(kind: target.kind, path: target.path)
            if !collected.contains(document) { collected.append(document) }
        }
        guard !collected.isEmpty else { return nil }
        self.kind = anchorKind
        relativeFolder = directory
        isRootLevel = rootLevel
        let order: (CourseChapterDocument, CourseChapterDocument) -> Bool = {
            $0.kind == $1.kind ? $0.path.localizedStandardCompare($1.path) == .orderedAscending
                : $0.kind.rawValue < $1.kind.rawValue
        }
        self.documents = collected.sorted(by: order)
        siblingDocuments = siblings.filter { !collected.contains($0) }.sorted(by: order)
        self.labels = labels
        if let title, !title.isEmpty {
            self.title = title
        } else if let folder, let name = folder.split(separator: "/").last {
            self.title = String(name)
        } else if let target, let label = labels[CourseChapterDocument(kind: target.kind, path: target.path).id] {
            self.title = label
        } else if !directory.isEmpty, let name = directory.split(separator: "/").last {
            self.title = String(name)
        } else {
            self.title = anchorSection.title
        }
    }

    public func contains(kind: DocumentKind, path: String) -> Bool {
        documents.contains(CourseChapterDocument(kind: kind, path: path))
    }

    public func counterpart(of target: ReaderDocumentTarget) -> ReaderDocumentTarget? {
        guard contains(kind: target.kind, path: target.path) else { return nil }
        let targetStem = Self.stem(of: target.path)
        return documents.first { document in
            document.kind != target.kind && Self.stem(of: document.path) == targetStem
        }.map { ReaderDocumentTarget(kind: $0.kind, path: $0.path) }
    }

    public func label(for path: String, kind: DocumentKind) -> String {
        labels[CourseChapterDocument(kind: kind, path: path).id]
            ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
    }

    private static func directory(of path: String) -> String {
        let value = (path as NSString).deletingLastPathComponent
        return value == "." ? "" : value
    }

    private static func stem(of path: String) -> String {
        let name = (path as NSString).lastPathComponent
        var value = (name as NSString).deletingPathExtension.lowercased()
        for suffix in [".exercise", ".exercises", ".note", ".notes", "-exercise", "-note"] where value.hasSuffix(suffix) {
            value = String(value.dropLast(suffix.count))
        }
        return value
    }
}
