nonisolated enum LookupProvider: String, CaseIterable, Identifiable, Sendable {
    case openAI = "openai"
    case infercom

    var id: String { rawValue }
    var name: String { self == .openAI ? "OpenAI" : "Infercom" }
    var model: String { self == .openAI ? "gpt-6-luna" : "gpt-oss-120b" }
    var host: String { self == .openAI ? "api.openai.com" : "api.infercom.ai" }
    var reasoningEffort: String { self == .openAI ? "none" : "low" }
    var modelDescription: String { "\(model) · \(self == .openAI ? "Reasoning off" : "Low reasoning")" }
}
