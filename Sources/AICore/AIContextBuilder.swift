import Foundation

public enum AIContextBuilder {
    public struct Context: Sendable {
        public let system: String
        public let citations: [AICitationSource]

        public init(system: String, citations: [AICitationSource]) {
            self.system = system
            self.citations = citations
        }
    }

    public static func build(settings: AISettings, material: AIMaterial, action: AISelectionAction,
                             includeDocument: Bool, learningMemory: LearningMemory, socratic: Bool,
                             compact: Bool = false, hintLevel: AIHintTier? = nil) -> Context {
        let citations = includeDocument ? AICitationBuilder.sources(for: material) : []
        let courseID = material.source?.courseID ?? material.chapter?.source.courseID
        let topicText = [material.title, material.chapter?.title, material.source?.path]
            .compactMap { $0 }.joined(separator: " ")
        let context = learningMemory.useInExplanations
            ? learningMemory.matchingContext(courseID: courseID, topicText: topicText) : nil
        let humanities = context?.humanitiesFocus != nil
        let memory = learningMemory.learningSection(courseID: courseID, courseName: material.chapter?.title,
                                                    topicText: topicText)
        let effectiveHintLevel = hintLevel ?? action.hintTier
        let systemAction: AISelectionAction
        if effectiveHintLevel != nil, action.hintTier != nil {
            // Hint actions carry the tier prompt in their action prompt; replace it
            // with the single dynamic system instruction below.
            systemAction = AISelectionAction(id: action.id, title: action.title, prompt: "", enabled: action.enabled)
        } else {
            systemAction = action
        }
        var system = AIPrompts.system(settings: settings, image: material.image != nil, action: systemAction,
                                      socratic: socratic, humanities: humanities, learningMemory: memory)
        if compact { system += "\n\n" + AIPrompts.readerBrief }
        if !citations.isEmpty {
            system += "\n\n" + AICitationBuilder.instruction(citations)
        }
        if let effectiveHintLevel { system += hintInstruction(for: effectiveHintLevel) }
        return Context(system: system, citations: citations)
    }

    /// The exact suffix appended for a hint tier. Includes the blank-line
    /// separator so stripping a legacy instruction leaves no stray newlines.
    static func hintInstruction(for hintLevel: AIHintTier) -> String {
        "\n\n" + hintText(for: hintLevel)
    }

    static func hintText(for hintLevel: AIHintTier) -> String {
        "当前提示层级：\(hintLevel.title)。" + hintLevel.prompt
    }

    /// Removes any hint tier instruction embedded in a saved or freshly built
    /// system string, wherever it appears relative to citation instructions.
    static func strippingHintInstruction(from system: String) -> String {
        var result = system
        for tier in AIHintTier.allCases {
            let instruction = hintInstruction(for: tier)
            while let range = result.range(of: instruction) {
                result.removeSubrange(range)
            }
            let bare = hintText(for: tier)
            while let range = result.range(of: bare) {
                var end = range.upperBound
                if result[end...].hasPrefix("\n\n") {
                    end = result.index(end, offsetBy: 2)
                } else if result[end...].hasPrefix("\n") {
                    end = result.index(after: end)
                }
                result.removeSubrange(range.lowerBound..<end)
                while result.hasSuffix("\n") { result.removeLast() }
            }
        }
        return result
    }

    /// Removes a standalone action prompt that older records embedded in the
    /// base system alongside a hint tier instruction.
    static func strippingPrompt(_ prompt: String, from system: String) -> String {
        guard !prompt.isEmpty else { return system }
        var result = system
        let separated = "\n\n" + prompt
        while let range = result.range(of: separated) {
            result.removeSubrange(range)
        }
        if result == prompt { return "" }
        if result.hasPrefix(prompt + "\n\n") {
            result.removeFirst(prompt.count + 2)
        }
        return result
    }

    /// Returns a base system string with only the instruction for `hintLevel`
    /// (if any) appended.
    static func applyingHintLevel(_ hintLevel: AIHintTier?, to baseSystem: String) -> String {
        let base = strippingHintInstruction(from: baseSystem)
        guard let hintLevel else { return base }
        return base + hintInstruction(for: hintLevel)
    }

    /// Detects a hint tier embedded in legacy system strings that stored the
    /// instruction at build time.
    static func detectedHintLevel(in system: String) -> AIHintTier? {
        AIHintTier.allCases.first { tier in
            system.contains(hintInstruction(for: tier)) || system.contains(hintText(for: tier))
        }
    }
}
