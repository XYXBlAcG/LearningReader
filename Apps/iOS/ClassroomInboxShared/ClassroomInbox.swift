import Foundation
import UniformTypeIdentifiers

struct ClassroomInboxCourse: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let key: String
    let title: String
}

enum ClassroomCaptureKind: String, Codable, Sendable {
    case image, pdf, text, presentation

    static let supportedTypes: [UTType] = [.image, .pdf, .plainText, .presentation]

    init?(type: UTType?, filename: String) {
        let ext = URL(fileURLWithPath: filename).pathExtension.lowercased()
        if type?.conforms(to: .image) == true { self = .image }
        else if type?.conforms(to: .pdf) == true || ext == "pdf" { self = .pdf }
        else if type?.conforms(to: .presentation) == true || ["ppt", "pptx", "key"].contains(ext) { self = .presentation }
        else if type?.conforms(to: .plainText) == true || type?.identifier == EnglishQuizShareInbox.markdownIdentifier || ["txt", "md", "markdown"].contains(ext) { self = .text }
        else { return nil }
    }

    func supportsPages(name: String) -> Bool {
        self == .pdf || (self == .presentation && URL(fileURLWithPath: name).pathExtension.lowercased() == "pptx")
    }
}

struct ClassroomCaptureFile: Sendable {
    let url: URL
    let name: String
    let kind: ClassroomCaptureKind

    init(url: URL, name: String, kind: ClassroomCaptureKind) {
        self.url = url
        self.name = name
        self.kind = kind
    }

    init(url: URL) throws {
        let values = try url.resourceValues(forKeys: [.contentTypeKey])
        let name = url.lastPathComponent
        guard let kind = ClassroomCaptureKind(type: values.contentType, filename: name) else { throw CocoaError(.fileReadUnknown) }
        self.init(url: url, name: name, kind: kind)
    }

    func copy(to target: URL) throws {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw CocoaError(.fileReadUnknown) }
        guard let count = values.fileSize, count <= ClassroomInbox.maximumFileBytes else { throw CocoaError(.fileReadTooLarge) }
        try FileManager.default.copyItem(at: url, to: target)
    }
}

enum ClassroomInboxError: LocalizedError {
    case empty, tooManyFiles, noteTooLong

    var errorDescription: String? {
        switch self {
        case .empty: "请先填写关键词或选择资料。"
        case .tooManyFiles: "每次最多收集 12 份资料，可分批添加到同一堂课。"
        case .noteTooLong: "这条速记太长，请分成几条记录。"
        }
    }
}

struct ClassroomInboxPacket: Codable, Identifiable, Sendable {
    struct File: Codable, Identifiable, Sendable {
        let id: UUID
        let name: String
        let kind: ClassroomCaptureKind

        var filename: String {
            let ext = URL(fileURLWithPath: name).pathExtension.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.prefix(12)
            return id.uuidString + (ext.isEmpty ? "" : "." + ext)
        }
    }

    let id: UUID
    let course: ClassroomInboxCourse?
    let date: Date
    let timeZoneID: String
    let notes: String
    let files: [File]

    init(course: ClassroomInboxCourse?, date: Date, notes: String, files: [ClassroomCaptureFile]) throws {
        let notes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !notes.isEmpty || !files.isEmpty else { throw ClassroomInboxError.empty }
        guard notes.utf8.count <= 40_000 else { throw ClassroomInboxError.noteTooLong }
        guard files.count <= 12 else { throw ClassroomInboxError.tooManyFiles }
        id = UUID()
        self.course = course
        self.date = date
        timeZoneID = TimeZone.current.identifier
        self.notes = notes
        self.files = files.map { .init(id: UUID(), name: String($0.name.prefix(180)), kind: $0.kind) }
    }
}

struct ClassroomInbox: Sendable {
    struct Context: Codable, Equatable, Sendable {
        let courses: [ClassroomInboxCourse]
        let selected: String?
    }

    static let folderName = "课堂收件箱"
    static let maximumFileBytes = 50 * 1024 * 1024
    let root: URL
    private var contextURL: URL { root.appendingPathComponent("classroom.json") }

    func publish(_ context: Context) throws {
        if (try? readContext()) == context { return }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(context).write(to: contextURL, options: .atomic)
    }

    func readContext() throws -> Context {
        let values = try contextURL.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? .max) <= 512_000 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return try JSONDecoder().decode(Context.self, from: Data(contentsOf: contextURL))
    }

    @discardableResult
    func enqueue(course: ClassroomInboxCourse?, date: Date = .now, notes: String, files: [ClassroomCaptureFile]) throws -> ClassroomInboxPacket {
        let packet = try ClassroomInboxPacket(course: course, date: date, notes: notes, files: files)
        let staging = root.appendingPathComponent("." + packet.id.uuidString)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        for (file, record) in zip(files, packet.files) {
            try file.copy(to: staging.appendingPathComponent(record.filename))
        }
        try JSONEncoder().encode(packet).write(to: staging.appendingPathComponent("packet.json"), options: .atomic)
        try FileManager.default.moveItem(at: staging, to: folder(for: packet.id))
        return packet
    }

    struct Pending: Sendable {
        let folder: URL
        let packet: Result<ClassroomInboxPacket, Error>
    }

    func pending() throws -> [Pending] {
        let entries = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey], options: .skipsHiddenFiles)
        return entries.compactMap { folder -> Pending? in
            guard folder.pathExtension == "classroom", let id = UUID(uuidString: folder.deletingPathExtension().lastPathComponent) else { return nil }
            return Pending(folder: folder, packet: Result {
                let attributes = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                guard attributes.isDirectory == true, attributes.isSymbolicLink != true else { throw CocoaError(.fileReadCorruptFile) }
                let manifest = folder.appendingPathComponent("packet.json")
                let values = try manifest.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true, (values.fileSize ?? .max) <= 96_000 else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                let packet = try JSONDecoder().decode(ClassroomInboxPacket.self, from: Data(contentsOf: manifest))
                guard packet.id == id, packet.files.count <= 12, Set(packet.files.map(\.id)).count == packet.files.count,
                      packet.notes.utf8.count <= 40_000, !packet.notes.isEmpty || !packet.files.isEmpty else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                return packet
            })
        }.sorted { ((try? $0.packet.get().date) ?? .distantFuture) < ((try? $1.packet.get().date) ?? .distantFuture) }
    }

    func contents(of packet: ClassroomInboxPacket) -> [ClassroomCaptureFile] {
        packet.files.map { ClassroomCaptureFile(url: folder(for: packet.id).appendingPathComponent($0.filename), name: $0.name, kind: $0.kind) }
    }

    private func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString).appendingPathExtension("classroom")
    }
}
