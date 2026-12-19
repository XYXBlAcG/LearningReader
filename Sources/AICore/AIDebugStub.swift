#if DEBUG
import Foundation

/// 验收用本地桩：仅在 DEBUG 构建且设置环境变量 `ZHIXU_AI_STUB=1` 时启用。
/// 请求仍按真实 `AIRequest` 编码，返回真实 SSE 事件流，便于在没有可用 API 额度时验证界面链路。
final class AIDebugStub: URLProtocol {
    static var isEnabled: Bool { ProcessInfo.processInfo.environment["ZHIXU_AI_STUB"] != nil }

    private let lock = NSLock()
    private var cancelled = false

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = Self.bodyData(of: request)
        let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
        let system = (object["instructions"] as? String)
            ?? ((object["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? ""
        let isResponses = object["instructions"] != nil || request.url?.path.hasSuffix("/responses") == true
        let status = Int(ProcessInfo.processInfo.environment["ZHIXU_AI_STUB"] ?? "1") ?? 1

        let url = request.url ?? URL(string: "https://stub.invalid")!
        let headers = ["Content-Type": "text/event-stream; charset=utf-8", "x-request-id": "stub-request"]
        if status != 1 {
            let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1",
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let message = "{\"error\":{\"message\":\"调试桩模拟服务错误（\(status)）\"}}"
            client?.urlProtocol(self, didLoad: Data(message.utf8))
            client?.urlProtocolDidFinishLoading(self)
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)

        let text = Self.replyText(system: system, body: object)
        let chunks = Self.chunks(of: text)
        let delay = UInt64((Int(ProcessInfo.processInfo.environment["ZHIXU_AI_STUB_DELAY_MS"] ?? "90") ?? 90)) * 1_000_000
        let queue = DispatchQueue(label: "app.zhixu.ai-debug-stub")
        var index = 0
        func emitNext() {
            if self.isCancelled { return }
            guard index < chunks.count else {
                let tail = isResponses
                    ? "data: {\"type\":\"response.completed\",\"response\":{\"usage\":{\"input_tokens\":64,\"output_tokens\":\(text.count)}}}\n\n"
                    : "data: {\"choices\":[{\"delta\":{},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":64,\"completion_tokens\":\(text.count)}}\n\ndata: [DONE]\n\n"
                self.client?.urlProtocol(self, didLoad: Data(tail.utf8))
                self.client?.urlProtocolDidFinishLoading(self)
                return
            }
            let piece = Self.escape(chunks[index])
            index += 1
            let event = isResponses
                ? "data: {\"type\":\"response.output_text.delta\",\"delta\":\"\(piece)\"}\n\n"
                : "data: {\"choices\":[{\"delta\":{\"content\":\"\(piece)\"}}]}\n\n"
            self.client?.urlProtocol(self, didLoad: Data(event.utf8))
            queue.asyncAfter(deadline: .now() + .nanoseconds(Int(delay))) { emitNext() }
        }
        emitNext()
    }

    override func stopLoading() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    private var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }

    private static func bodyData(of request: URLRequest) -> Data {
        if let data = request.httpBody { return data }
        guard let stream = request.httpBodyStream else { return Data() }
        stream.open()
        defer { stream.close() }
        var data = Data()
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
        defer { buffer.deallocate() }
        while stream.hasBytesAvailable {
            let read = stream.read(buffer, maxLength: 4096)
            if read <= 0 { break }
            data.append(buffer, count: read)
        }
        return data
    }

    private static func replyText(system: String, body: [String: Any]) -> String {
        if system.contains("预测他接下来最可能向 AI 提问") {
            return #"{"questions":["这里的 λ 项起什么作用？","为什么前驱数要从零开始定义？","能举一个具体例子吗？"]}"#
        }
        if system.contains("梳理一份 PDF 的大纲") {
            let user = lastUserText(body)
            let total = Int(match(user, pattern: #"总页数：(\d+)"#) ?? "0") ?? 12
            let candidates: [(String, Int, Int, String)] = [
                ("开篇与使用说明", 1, 1, "文档开头的说明与目录"),
                ("第一部分 · 核心概念", 2, 1, "引入主要概念与术语"),
                ("基本定义与记号", 2, 2, "建立后文需要的符号"),
                ("方法与推导过程", min(4, total), 1, "逐步推导主要结论"),
                ("关键例子", min(6, total), 2, "用具体例子说明用法"),
                ("进一步的性质", min(8, total), 1, "讨论成立条件与边界"),
                ("常见误区", min(10, total), 2, "容易混淆的点"),
                ("总结与回顾", total, 1, "收束全文"),
            ]
            let items = candidates.filter { $0.1 >= 1 && $0.1 <= max(total, 1) }
            let json = items.map { title, page, level, summary in
                "{\"title\":\"\(title)\",\"page\":\(page),\"level\":\(level),\"summary\":\"\(summary)\"}"
            }.joined(separator: ",")
            return "{\"items\":[\(json)]}"
        }
        return """
        （调试模拟回答）这段内容讲的是 **后继函数与前驱函数的构造**：

        1. 先用二元组 $(a, b)$ 表示一对函数，取第一项用 $T$，取第二项用 $F$；
        2. 再通过应用一次函数 $f$ 两次完成 +1，构造出 $\\Phi$；
        3. 把 $\\Phi$ 应用到 $(\\lambda z. z00)$ 上，取第二项就得到前驱。

        $$
        \\Phi \\equiv (\\lambda p.\\lambda z. z\\,(S(pT))(pT))
        $$

        需要注意：$P(0)$ 的结果仍是 $0$，这说明前驱函数在零处做了截断。如果还有不清楚的步骤，可以继续追问。
        """
    }

    private static func lastUserText(_ body: [String: Any]) -> String {
        if let input = body["input"] as? [[String: Any]], let last = input.last {
            if let text = last["content"] as? String { return text }
            if let parts = last["content"] as? [[String: Any]] {
                return parts.compactMap { $0["text"] as? String }.joined(separator: "\n")
            }
        }
        if let messages = body["messages"] as? [[String: Any]], let last = messages.last {
            return (last["content"] as? String) ?? ""
        }
        return ""
    }

    private static func match(_ text: String, pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }

    private static func chunks(of text: String) -> [String] {
        var result: [String] = []
        var current = ""
        for character in text {
            current.append(character)
            if current.count >= 6 {
                result.append(current)
                current = ""
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    private static func escape(_ text: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [text], options: [])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(array.dropFirst(2).dropLast(2))
    }
}
#endif
