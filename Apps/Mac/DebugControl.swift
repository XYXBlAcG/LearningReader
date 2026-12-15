#if DEBUG
import AppKit
import Foundation
import Network
import WebKit

/// Loopback-only control endpoint for automated acceptance runs in Debug builds.
/// Discovery: /tmp/zhixu-debug-control.json holds the port and per-launch token.
@MainActor
final class DebugControl {
    static let shared = DebugControl()

    private weak var reader: ReaderController?
    private weak var toast: ToastCenter?
    private var server: DebugHTTPServer?
    private var started = false

    func attach(reader: ReaderController, toast: ToastCenter) {
        self.reader = reader
        self.toast = toast
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard !started else { return }
        started = true
        let token = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        let server = DebugHTTPServer(token: token)
        server.handler = { [weak self] request in
            guard let self else { return .init(status: 503, body: ["ok": false, "error": "app gone"]) }
            return await self.handle(request)
        }
        server.onReady = { [weak self] port in
            Task { @MainActor in
                self?.publish(port: port, token: token)
            }
        }
        do {
            try server.start()
            self.server = server
        } catch {
            NSLog("ZHIXU_DEBUG_CONTROL failed: %@", error.localizedDescription)
        }
    }

    private func publish(port: UInt16, token: String) {
        let info: [String: Any] = [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "port": Int(port),
            "token": token,
            "startedAt": ISO8601DateFormatter().string(from: Date()),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: "/tmp/zhixu-debug-control.json"))
        NSLog("ZHIXU_DEBUG_CONTROL listening on 127.0.0.1:%d", Int(port))
    }

    private func handle(_ request: DebugHTTPRequest) async -> DebugHTTPResponse {
        switch (request.method, request.path) {
        case ("GET", "/health"):
            return .init(body: ["ok": true, "pid": ProcessInfo.processInfo.processIdentifier])
        case ("GET", "/state"):
            return await state()
        case ("POST", "/eval"):
            return await evaluate(request.json["js"] as? String ?? "")
        case ("POST", "/toast"):
            let text = request.json["text"] as? String ?? "测试提示"
            toast?.show(text, icon: request.json["icon"] as? String ?? "checkmark.circle.fill")
            return .init(body: ["ok": true, "text": text])
        case ("GET", "/screenshot"), ("POST", "/screenshot"):
            let path = request.query["path"] ?? (request.json["path"] as? String) ?? "/tmp/zhixu-webview.png"
            return await screenshot(path: path)
        case ("POST", "/press"):
            return press(label: request.json["label"] as? String ?? "")
        case ("GET", "/ax"), ("POST", "/ax"):
            return inspectAX(query: request.query["q"] ?? (request.json["q"] as? String) ?? "")
        case ("POST", "/window/press"):
            return press(label: request.json["label"] as? String ?? "")
        default:
            return .init(status: 404, body: ["ok": false, "error": "unknown route \(request.method) \(request.path)"])
        }
    }

    private func state() async -> DebugHTTPResponse {
        var windows: [[String: Any]] = []
        for window in NSApp.windows where window.isVisible {
            windows.append([
                "number": window.windowNumber,
                "title": window.title,
                "key": window.isKeyWindow,
                "frame": ["x": window.frame.origin.x, "y": window.frame.origin.y, "w": window.frame.width, "h": window.frame.height],
            ])
        }
        var payload: [String: Any] = [
            "ok": true,
            "pid": ProcessInfo.processInfo.processIdentifier,
            "windows": windows,
            "webView": reader?.webView != nil,
        ]
        if let state = reader?.state {
            payload["reader"] = [
                "title": state.title,
                "path": state.path,
                "kind": state.documentKind ?? "",
                "hasDocument": state.hasDocument,
                "canBack": state.canBack,
                "canForward": state.canForward,
                "immersive": state.immersive,
                "panel": state.panel,
                "pinned": state.pinned,
                "searchStatus": state.searchStatus ?? "",
            ]
        }
        if let web = reader?.webView {
            let summary = try? await web.callAsyncJavaScript(
                """
                const article = document.getElementById('article');
                const prose = article && article.firstElementChild;
                return JSON.stringify({
                  title: document.title,
                  ready: document.readyState,
                  crumb: (document.getElementById('crumb') || {}).textContent || '',
                  articleLength: prose ? prose.textContent.length : 0,
                  highlights: (window.CSS && window.CSS.highlights) ? [...CSS.highlights.keys()] : [],
                  selection: (window.getSelection() || {}).toString ? window.getSelection().toString().slice(0, 80) : '',
                  scrollTop: article ? Math.round(article.scrollTop) : 0
                });
                """, arguments: [:], in: nil, contentWorld: .page)
            if let text = summary as? String, let data = text.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data) {
                payload["page"] = decoded
            } else if let summary {
                payload["page"] = String(describing: summary)
            }
        }
        return .init(body: payload)
    }

    private func evaluate(_ js: String) async -> DebugHTTPResponse {
        guard let web = reader?.webView else {
            return .init(status: 409, body: ["ok": false, "error": "reader web view not attached"])
        }
        guard !js.isEmpty else {
            return .init(status: 400, body: ["ok": false, "error": "missing js"])
        }
        do {
            let value = try await web.callAsyncJavaScript(js, arguments: [:], in: nil, contentWorld: .page)
            if let value = value as? String {
                return .init(body: ["ok": true, "value": value])
            }
            if let value, JSONSerialization.isValidJSONObject(value) {
                return .init(body: ["ok": true, "value": value])
            }
            if let value {
                return .init(body: ["ok": true, "value": String(describing: value)])
            }
            return .init(body: ["ok": true, "value": NSNull()])
        } catch {
            return .init(status: 500, body: ["ok": false, "error": error.localizedDescription])
        }
    }

    private func screenshot(path: String) async -> DebugHTTPResponse {
        guard let web = reader?.webView else {
            return .init(status: 409, body: ["ok": false, "error": "reader web view not attached"])
        }
        do {
            let config = WKSnapshotConfiguration()
            config.rect = web.bounds
            let image = try await web.takeSnapshot(configuration: config)
            guard let tiff = image.tiffRepresentation,
                  let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else {
                return .init(status: 500, body: ["ok": false, "error": "snapshot encode failed"])
            }
            try png.write(to: URL(fileURLWithPath: path))
            return .init(body: ["ok": true, "path": path, "width": Int(image.size.width), "height": Int(image.size.height)])
        } catch {
            return .init(status: 500, body: ["ok": false, "error": error.localizedDescription])
        }
    }

    private func press(label: String) -> DebugHTTPResponse {
        guard !label.isEmpty else {
            return .init(status: 400, body: ["ok": false, "error": "missing label"])
        }
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        var exact: [(AXUIElement, [AXUIElement], String)] = []
        var fuzzy: [(AXUIElement, [AXUIElement], String)] = []
        func walk(_ element: AXUIElement, _ ancestors: [AXUIElement], _ depth: Int) {
            guard depth < 24 else { return }
            let title = stringAttribute(element, kAXTitleAttribute) ?? ""
            let desc = stringAttribute(element, kAXDescriptionAttribute) ?? ""
            let ident = stringAttribute(element, kAXIdentifierAttribute) ?? ""
            let value = valueString(element)
            let placeholder = stringAttribute(element, kAXPlaceholderValueAttribute) ?? ""
            let name = [title, desc, ident, value, placeholder].filter { !$0.isEmpty }.joined(separator: " | ")
            if [title, desc, ident, value, placeholder].contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) {
                exact.append((element, ancestors, name))
            } else if [title, desc, ident, placeholder].joined(separator: " ").localizedCaseInsensitiveContains(label) {
                fuzzy.append((element, ancestors, name))
            }
            for child in elementChildren(element) { walk(child, ancestors + [element], depth + 1) }
        }
        walk(app, [], 0)
        for (element, ancestors, name) in (exact.isEmpty ? fuzzy : exact) {
            if canPress(element), AXUIElementPerformAction(element, kAXPressAction as CFString) == .success {
                return .init(body: ["ok": true, "pressed": name])
            }
            // SwiftUI form labels carry the text in AXValue; the toggle is their row sibling.
            if let parent = ancestors.last {
                for sibling in elementChildren(parent) where canPress(sibling) {
                    if AXUIElementPerformAction(sibling, kAXPressAction as CFString) == .success {
                        return .init(body: ["ok": true, "pressed": name + " → sibling"])
                    }
                }
            }
        }
        return .init(status: 404, body: ["ok": false, "error": "no pressable match", "seen": (exact + fuzzy).map { $0.2 }])
    }

    private func canPress(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success,
              let actions = names as? [String] else { return false }
        return actions.contains(kAXPressAction as String)
    }

    private func inspectAX(query: String) -> DebugHTTPResponse {
        let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
        var rows: [[String: Any]] = []
        func walk(_ element: AXUIElement, _ depth: Int) {
            guard depth < 24, rows.count < 300 else { return }
            let title = stringAttribute(element, kAXTitleAttribute) ?? ""
            let desc = stringAttribute(element, kAXDescriptionAttribute) ?? ""
            let ident = stringAttribute(element, kAXIdentifierAttribute) ?? ""
            let value = valueString(element)
            let placeholder = stringAttribute(element, kAXPlaceholderValueAttribute) ?? ""
            let role = stringAttribute(element, kAXRoleAttribute) ?? ""
            let haystack = [title, desc, ident, value, placeholder].joined(separator: " ")
            let matches = query.isEmpty
                ? !title.isEmpty || !desc.isEmpty || !value.isEmpty || !placeholder.isEmpty
                : haystack.localizedCaseInsensitiveContains(query)
            if matches {
                var names: CFArray?
                let actions = AXUIElementCopyActionNames(element, &names) == .success ? names as? [String] ?? [] : []
                rows.append([
                    "role": role, "title": title, "desc": desc,
                    "value": value, "placeholder": placeholder, "id": ident, "actions": actions,
                ])
            }
            for child in elementChildren(element) { walk(child, depth + 1) }
        }
        walk(app, 0)
        return .init(body: ["ok": true, "count": rows.count, "matches": rows])
    }

    private func valueString(_ element: AXUIElement) -> String {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &value) == .success,
              let value else { return "" }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return ""
    }

    private func stringAttribute(_ element: AXUIElement, _ name: String) -> String? {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private func elementChildren(_ element: AXUIElement) -> [AXUIElement] {
        var value: AnyObject?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &value) == .success,
              let children = value as? [AXUIElement] else { return [] }
        return children
    }
}

struct DebugHTTPRequest {
    let method: String
    let path: String
    let query: [String: String]
    let json: [String: Any]
}

struct DebugHTTPResponse {
    var status: Int = 200
    var body: [String: Any]
}

final class DebugHTTPServer {
    var handler: ((DebugHTTPRequest) async -> DebugHTTPResponse)?
    var onReady: ((UInt16) -> Void)?
    private var listener: NWListener?
    private let token: String
    private let queue = DispatchQueue(label: "app.zhixu.debug-control")
    private(set) var port: UInt16?

    init(token: String) {
        self.token = token
    }

    func start() throws {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in
            self?.accept(connection)
        }
        listener.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                guard let self else { return }
                let value = listener.port?.rawValue ?? 0
                self.port = value
                self.onReady?(value)
            case .failed(let error):
                NSLog("ZHIXU_DEBUG_CONTROL listener failed: %@", error.localizedDescription)
            default:
                break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, buffer: Data())
    }

    private func read(_ connection: NWConnection, buffer: Data) {
        var buffer = buffer
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data { buffer.append(data) }
            if let request = self.parse(buffer) {
                self.dispatch(request, on: connection)
                return
            }
            if isComplete || error != nil {
                connection.cancel()
                return
            }
            self.read(connection, buffer: buffer)
        }
    }

    private func parse(_ data: Data) -> (method: String, path: String, query: [String: String], body: Data)? {
        guard let headerRange = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let headerText = String(decoding: data[..<headerRange.lowerBound], as: UTF8.self)
        let lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return nil }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else { return nil }
        let method = String(parts[0])
        let target = String(parts[1])
        var path = target
        var query: [String: String] = [:]
        if let mark = target.firstIndex(of: "?") {
            path = String(target[..<mark])
            for pair in target[target.index(after: mark)...].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                let key = kv.first.map { String($0).removingPercentEncoding ?? String($0) } ?? ""
                let value = kv.count > 1 ? (String(kv[1]).removingPercentEncoding ?? String(kv[1])) : ""
                query[key] = value
            }
        }
        var contentLength = 0
        var authorized = false
        for line in lines.dropFirst() {
            let lower = line.lowercased()
            if lower.hasPrefix("content-length:") {
                contentLength = Int(line.split(separator: ":").dropFirst().joined().trimmingCharacters(in: .whitespaces)) ?? 0
            }
            if lower.hasPrefix("authorization:"), line.contains(token) { authorized = true }
        }
        if query["token"] == token { authorized = true }
        guard authorized else {
            return (method: "UNAUTHORIZED", path: path, query: query, body: Data())
        }
        let bodyStart = headerRange.upperBound
        guard data.count - bodyStart >= contentLength else { return nil }
        return (method: method, path: path, query: query, body: data[bodyStart..<(bodyStart + contentLength)])
    }

    private func dispatch(_ parsed: (method: String, path: String, query: [String: String], body: Data), on connection: NWConnection) {
        if parsed.method == "UNAUTHORIZED" {
            respond(connection, .init(status: 401, body: ["ok": false, "error": "missing or invalid token"]))
            return
        }
        let json = (try? JSONSerialization.jsonObject(with: parsed.body)) as? [String: Any] ?? [:]
        let request = DebugHTTPRequest(method: parsed.method, path: parsed.path, query: parsed.query, json: json)
        Task { [weak self] in
            guard let self, let handler = self.handler else { return }
            let response = await handler(request)
            self.respond(connection, response)
        }
    }

    private func respond(_ connection: NWConnection, _ response: DebugHTTPResponse) {
        let data = (try? JSONSerialization.data(withJSONObject: response.body, options: [.sortedKeys])) ?? Data("{}".utf8)
        let head = "HTTP/1.1 \(response.status) \(response.status == 200 ? "OK" : "ERROR")\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(head.utf8)
        payload.append(data)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}
#endif
