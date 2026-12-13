import Foundation

/// Only explicit commands from final ASR events qualify. No general model fallback.
struct VoiceCommands {
    enum Request: Equatable { case workbench(String), knowledge(String) }
    private var recent: [(String, String)] = []

    mutating func accept(_ text: String, session: String, aliases: [String]) -> Request? {
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !session.isEmpty, session.utf8.count <= 512, (1...1000).contains(phrase.count),
              !recent.contains(where: { $0.0 == session && $0.1 == phrase }) else { return nil }
        let request: Request
        if AAVoice.parse(phrase, aliases: aliases) != nil {
            request = .workbench(phrase)
        } else {
            let triggers = ["查知识库", "查询知识库", "有问必答"]
            guard let prefix = triggers.first(where: phrase.hasPrefix) else { return nil }
            let tail = phrase.dropFirst(prefix.count)
            guard let first = tail.first, " ，,：:、".contains(first) else { return nil }
            let question = tail.trimmingCharacters(in: CharacterSet(charactersIn: " ，,：:、"))
            guard !question.isEmpty else { return nil }
            request = .knowledge(question)
        }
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
