import Foundation

/// Explicit commands take precedence. Ordinary questions require foreground opt-in.
struct VoiceCommands {
    enum Request: Equatable { case workbench(String), knowledge(String), model(String) }
    private var recent: [(String, String)] = []

    mutating func accept(_ text: String, session: String, aliases: [String],
                         questions: Bool = false, background: Bool = false) -> Request? {
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !session.kbTrimmed.isEmpty, session.utf8.count <= 512, (1...1000).contains(phrase.count),
              !recent.contains(where: { $0.0 == session && $0.1 == phrase }) else { return nil }
        let request: Request
        let triggers = ["查知识库", "查询知识库", "有问必答", "问模型"]
        if AAVoice.parse(phrase, aliases: aliases) != nil {
            guard !background else { return nil }
            request = .workbench(phrase)
        } else if let prefix = triggers.first(where: phrase.hasPrefix) {
            let tail = phrase.dropFirst(prefix.count)
            guard let first = tail.first, " ，,：:、".contains(first) else { return nil }
            let question = tail.trimmingCharacters(in: CharacterSet(charactersIn: " ，,：:、"))
            guard !question.isEmpty else { return nil }
            request = prefix == "问模型" ? .model(question) : .knowledge(question)
        } else if questions && !background && GlassesQuestion.matches(phrase, aliases: aliases) {
            request = .model(phrase)
        } else { return nil }
        recent.append((session, phrase))
        if recent.count > 32 { recent.removeFirst() }
        return request
    }
}

#if os(iOS)
import Combine

@MainActor final class VoiceResults: ObservableObject {
    @Published var message = ""
    var commands = VoiceCommands()
    var task: Task<Void, Never>?
    func stop() {
        task?.cancel(); task = nil
        commands = VoiceCommands()
        message = ""
    }
}
#endif
