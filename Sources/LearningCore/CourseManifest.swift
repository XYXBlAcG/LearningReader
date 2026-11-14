import Foundation

public enum DocumentKind: String, Codable, Sendable { case note, exercise }

public struct CourseWorkflow: Codable, Sendable {
    public let title: String
    public let program: String
    public let arguments: [String]
    public static let propertyNames: Set<String> = ["title", "program", "arguments"]
    public init(title: String, program: String, arguments: [String]) {
        self.title = title
        self.program = program
        self.arguments = arguments
    }
}

public struct CourseSection: Codable, Sendable {
    public let kind: DocumentKind
    public let path: String
    public let title: String
    public static let propertyNames: Set<String> = ["kind", "path", "title"]
    public init(kind: DocumentKind, path: String, title: String) {
        self.kind = kind
        self.path = path
        self.title = title
    }
}

public struct CourseManifest: Codable, Sendable {
    public let schemaVersion: Int
    public let title: String
    public let entry: String
    public let sections: [CourseSection]
    public let assets: [String]
    public let exclude: [String]?
    public let redirects: String?
    public let workflow: CourseWorkflow?
    public let documents: [String]?
    public let toolboxRegistry: String?
    public let toolboxBindings: String?
    public static let propertyNames: Set<String> = ["schemaVersion", "title", "entry", "sections", "assets", "exclude", "redirects", "workflow", "documents", "toolboxRegistry", "toolboxBindings"]
    public init(schemaVersion: Int, title: String, entry: String, sections: [CourseSection], assets: [String], exclude: [String]? = nil, redirects: String? = nil, workflow: CourseWorkflow? = nil, documents: [String]? = nil, toolboxRegistry: String? = nil, toolboxBindings: String? = nil) {
        self.schemaVersion = schemaVersion
        self.title = title
        self.entry = entry
        self.sections = sections
        self.assets = assets
        self.exclude = exclude
        self.redirects = redirects
        self.workflow = workflow
        self.documents = documents
        self.toolboxRegistry = toolboxRegistry
        self.toolboxBindings = toolboxBindings
    }
}
