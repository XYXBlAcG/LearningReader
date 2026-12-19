import Foundation

public struct CourseVocabularyCatalog: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Identifiable, Hashable, Sendable {
        public let id: String
        public let term: String
        public let variants: [String]
        public let meaning: String
        public let usage: String

        public init(id: String, term: String, variants: [String], meaning: String, usage: String = "") {
            self.id = id
            self.term = term
            self.variants = variants
            self.meaning = meaning
            self.usage = usage
        }
    }

    public let schemaVersion: Int
    public let entries: [Entry]

    public init(schemaVersion: Int = 1, entries: [Entry]) {
        self.schemaVersion = schemaVersion
        self.entries = entries
    }
}

public enum CourseVocabulary {
    public static let fileName = "vocabulary.json"
    public static let maxFileBytes = 2 * 1024 * 1024

    public static func emptyData() -> Data {
        Data("{\"schemaVersion\":1,\"entries\":[]}".utf8)
    }

    public static func build(root: URL) throws -> Data {
        let candidate = root.appendingPathComponent(fileName)
        guard FileManager.default.fileExists(atPath: candidate.path) else { return emptyData() }
        let url = try CoursePath.file(fileName, in: root)
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard values.isSymbolicLink != true, values.isRegularFile == true else {
            throw ReaderError.course("vocabulary.json：必须是课程根目录内的普通文件。")
        }
        guard (values.fileSize ?? 0) <= maxFileBytes else {
            throw ReaderError.course("vocabulary.json：文件不能超过 2 MB。")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw ReaderError.course("vocabulary.json：无法读取（\(error.localizedDescription)）。")
        }
        return try normalize(data)
    }

    public static func decode(_ data: Data) throws -> CourseVocabularyCatalog {
        try JSONDecoder().decode(CourseVocabularyCatalog.self, from: normalize(data))
    }

    public static func normalize(_ data: Data) throws -> Data {
        guard data.count <= maxFileBytes else {
            throw ReaderError.course("vocabulary.json：文件不能超过 2 MB。")
        }
        guard String(data: data, encoding: .utf8) != nil else {
            throw ReaderError.course("vocabulary.json：文件必须是 UTF-8 编码。")
        }
        let root: Any
        do {
            root = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw ReaderError.course("vocabulary.json：JSON 无法解析（\(error.localizedDescription)）。")
        }
        guard let object = root as? [String: Any] else {
            throw ReaderError.course("vocabulary.json：顶层必须是对象。")
        }
        let allowedTop = Set(["schemaVersion", "entries"])
        if let extra = Set(object.keys).subtracting(allowedTop).sorted().first {
            throw ReaderError.course("vocabulary.json：包含不支持的字段 \(extra)。")
        }
        guard object["schemaVersion"] != nil else {
            throw ReaderError.course("vocabulary.json：缺少 schemaVersion 字段。")
        }
        guard let version = object["schemaVersion"] as? NSNumber, CFGetTypeID(version) != CFBooleanGetTypeID() else {
            throw ReaderError.course("vocabulary.json：schemaVersion 必须是整数 1。")
        }
        guard version.doubleValue == 1 else {
            throw ReaderError.course("vocabulary.json：schemaVersion 必须为 1。")
        }
        guard let rawEntries = object["entries"] else {
            throw ReaderError.course("vocabulary.json：缺少 entries 字段。")
        }
        guard let entries = rawEntries as? [Any] else {
            throw ReaderError.course("vocabulary.json：entries 必须是数组。")
        }
        guard entries.count <= 3000 else {
            throw ReaderError.course("vocabulary.json：entries 不能超过 3000 条。")
        }

        let allowedEntry = Set(["id", "term", "variants", "meaning", "usage"])
        let idPattern = "^[a-z0-9][a-z0-9._-]{0,79}$"
        var catalog: [CourseVocabularyCatalog.Entry] = []
        catalog.reserveCapacity(entries.count)
        var seenIDs = Set<String>()
        var surfaceOwners: [String: (index: Int, id: String)] = [:]

        for (index, raw) in entries.enumerated() {
            let position = "第 \(index + 1) 条"
            guard let item = raw as? [String: Any] else {
                throw ReaderError.course("vocabulary.json：\(position)必须是对象。")
            }
            if let extra = Set(item.keys).subtracting(allowedEntry).sorted().first {
                throw ReaderError.course("vocabulary.json：\(position)包含不支持的字段 \(extra)。")
            }
            guard let rawID = item["id"] else {
                throw ReaderError.course("vocabulary.json：\(position)缺少 id 字段。")
            }
            guard let id = rawID as? String else {
                throw ReaderError.course("vocabulary.json：\(position)的 id 必须是字符串。")
            }
            guard id.range(of: idPattern, options: .regularExpression) != nil else {
                throw ReaderError.course("vocabulary.json：\(position)（id \(id)）的 id 格式无效。")
            }
            let label = "第 \(index + 1) 条（id \(id)）"
            guard seenIDs.insert(id).inserted else {
                throw ReaderError.course("vocabulary.json：\(label)的 id 与前面的条目重复。")
            }

            guard item["term"] != nil else {
                throw ReaderError.course("vocabulary.json：\(label)缺少 term 字段。")
            }
            guard let rawTerm = item["term"] as? String else {
                throw ReaderError.course("vocabulary.json：\(label)的 term 必须是字符串。")
            }
            let term = rawTerm.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty else {
                throw ReaderError.course("vocabulary.json：\(label)的 term 不能为空。")
            }
            guard term.count >= 2 else {
                throw ReaderError.course("vocabulary.json：\(label)的 term 至少需要 2 个字符。")
            }
            guard term.count <= 120 else {
                throw ReaderError.course("vocabulary.json：\(label)的 term 不能超过 120 个字符。")
            }

            var variants: [String]
            if let rawVariants = item["variants"] {
                guard let list = rawVariants as? [Any] else {
                    throw ReaderError.course("vocabulary.json：\(label)的 variants 必须是数组。")
                }
                guard list.count <= 12 else {
                    throw ReaderError.course("vocabulary.json：\(label)的 variants 不能超过 12 个。")
                }
                variants = []
                for (variantIndex, value) in list.enumerated() {
                    guard let rawVariant = value as? String else {
                        throw ReaderError.course("vocabulary.json：\(label)的 variants[\(variantIndex)] 必须是字符串。")
                    }
                    let variant = rawVariant.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !variant.isEmpty else {
                        throw ReaderError.course("vocabulary.json：\(label)的 variants[\(variantIndex)] 不能为空。")
                    }
                    guard variant.count >= 2 else {
                        throw ReaderError.course("vocabulary.json：\(label)的 variants[\(variantIndex)] 至少需要 2 个字符。")
                    }
                    guard variant.count <= 80 else {
                        throw ReaderError.course("vocabulary.json：\(label)的 variants[\(variantIndex)] 不能超过 80 个字符。")
                    }
                    variants.append(variant)
                }
                if variants.isEmpty { variants = [term] }
            } else {
                variants = [term]
            }
            for (variantIndex, variant) in variants.enumerated() {
                guard variant.count >= 2 else {
                    throw ReaderError.course("vocabulary.json：\(label)的 variants[\(variantIndex)] 至少需要 2 个字符。")
                }
                guard variant.count <= 80 else {
                    throw ReaderError.course("vocabulary.json：\(label)的 variants[\(variantIndex)] 不能超过 80 个字符。")
                }
            }

            guard item["meaning"] != nil else {
                throw ReaderError.course("vocabulary.json：\(label)缺少 meaning 字段。")
            }
            guard let meaning = item["meaning"] as? String else {
                throw ReaderError.course("vocabulary.json：\(label)的 meaning 必须是字符串。")
            }
            guard !meaning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw ReaderError.course("vocabulary.json：\(label)的 meaning 不能为空。")
            }
            guard meaning.count <= 2000 else {
                throw ReaderError.course("vocabulary.json：\(label)的 meaning 不能超过 2000 个字符。")
            }

            let usage: String
            if let rawUsage = item["usage"] {
                guard let value = rawUsage as? String else {
                    throw ReaderError.course("vocabulary.json：\(label)的 usage 必须是字符串。")
                }
                guard value.count <= 4000 else {
                    throw ReaderError.course("vocabulary.json：\(label)的 usage 不能超过 4000 个字符。")
                }
                usage = value
            } else {
                usage = ""
            }

            for surface in [term] + variants {
                let folded = asciiFold(surface)
                if let owner = surfaceOwners[folded], owner.index != index {
                    throw ReaderError.course("vocabulary.json：\(label)的 \(surface) 与第 \(owner.index + 1) 条（id \(owner.id)）重复。")
                }
                if surfaceOwners[folded] == nil {
                    surfaceOwners[folded] = (index, id)
                }
            }

            catalog.append(.init(id: id, term: term, variants: variants, meaning: meaning, usage: usage))
        }

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(CourseVocabularyCatalog(schemaVersion: 1, entries: catalog))
    }

    private static func asciiFold(_ value: String) -> String {
        var scalars = String.UnicodeScalarView()
        for scalar in value.unicodeScalars {
            if scalar.value >= 65 && scalar.value <= 90, let lowered = UnicodeScalar(scalar.value + 32) {
                scalars.append(lowered)
            } else {
                scalars.append(scalar)
            }
        }
        return String(scalars)
    }
}
