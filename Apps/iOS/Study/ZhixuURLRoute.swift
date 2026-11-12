import Foundation

enum ZhixuURLRoute {
    case createNote(title: String, body: String)
    case appendNote(key: String, text: String)
    case updateNote(key: String, title: String?, body: String?)
    case deleteNote(key: String)
    case openNote(key: String)
    case runAgent(command: String)
    case refreshRepository
    case createHandwrittenNote

    init?(_ url: URL) {
        guard url.scheme == "zhixu",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var values: [String: String] = [:]
        for item in components.queryItems ?? [] {
            if let value = item.value { values[item.name] = value }
        }
        switch (components.host ?? "", components.path) {
        case ("note", "/create"):
            self = .createNote(title: values["title"] ?? "未命名笔记", body: values["body"] ?? "")
        case ("note", "/append"):
            guard let key = values["id"] ?? values["title"] else { return nil }
            self = .appendNote(key: key, text: values["text"] ?? "")
        case ("note", "/update"):
            guard let key = values["id"] ?? values["title"] else { return nil }
            self = .updateNote(key: key, title: values["title"], body: values["body"])
        case ("note", "/delete"):
            guard let key = values["id"] ?? values["title"] else { return nil }
            self = .deleteNote(key: key)
        case ("note", "/open"):
            guard let key = values["id"] ?? values["title"] else { return nil }
            self = .openNote(key: key)
        case ("agent", "/run"):
            guard let command = values["command"], !command.isEmpty else { return nil }
            self = .runAgent(command: command)
        case ("repo", "/refresh"):
            self = .refreshRepository
        case ("handwritten", "/create"):
            self = .createHandwrittenNote
        default:
            return nil
        }
    }
}
