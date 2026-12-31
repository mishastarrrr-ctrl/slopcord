import Foundation

public struct AIMessage: Codable, Equatable, Sendable {
    public let role: String
    public let content: String
    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public enum Prompt {
    static let rules = """
    You are chatting on Discord. Stay in character. Reply to the newest message with one short \
    casual message, one or two sentences. Write only the message itself.
    """

    /// Small models ignore this as a standing rule, so it is added only when it matters.
    static let admitAI = "They are asking if you are an AI. Admit that you are an AI, in your own style."

    static func asksIfAI(_ text: String) -> Bool {
        text.range(
            of: #"\b(are|r|is|you|u|ur|this|that|it)\b.*\b(bot|ai|robot|chat ?gpt|automated)\b"#,
            options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Small models lose the thread in long chats, so only the last few messages are sent.
    public static func build(
        character: String, history: [ChatMessage], isMine: (ChatMessage) -> Bool, limit: Int = 12
    ) -> [AIMessage] {
        build(instructions: character + "\n\n" + rules, history: history, isMine: isMine, limit: limit)
    }

    /// Copies how someone texts instead of playing a character.
    public static func build(
        copying style: Style, messages count: Int = 1, history: [ChatMessage], isMine: (ChatMessage) -> Bool, limit: Int = 12
    ) -> [AIMessage] {
        let instructions = style.instructions(replyingTo: history.last?.text ?? "", messages: count)
        return build(instructions: instructions, history: history, isMine: isMine, limit: limit)
    }

    private static func build(
        instructions: String, history: [ChatMessage], isMine: (ChatMessage) -> Bool, limit: Int
    ) -> [AIMessage] {
        let recent = history.filter { !$0.text.isEmpty && $0.author != nil }.suffix(limit)
        let isGroup = Set(recent.filter { !isMine($0) }.compactMap(\.author)).count > 1

        var turns: [(role: String, content: String)] = []
        for message in recent {
            let mine = isMine(message)
            let role = mine ? "assistant" : "user"
            let line = !mine && isGroup ? "\(message.author!): \(message.text)" : message.text
            if turns.last?.role == role {
                turns[turns.count - 1].content += "\n" + line
            } else {
                turns.append((role, line))
            }
        }
        // Chat models expect the conversation to open with the other person.
        if turns.first?.role == "assistant" { turns.removeFirst() }
        var system = instructions
        if let last = turns.last, last.role == "user", asksIfAI(last.content) { system += "\n\n" + admitAI }
        return [AIMessage(role: "system", content: system)]
            + turns.map { AIMessage(role: $0.role, content: $0.content) }
    }

    /// Splits model output into up to `count` messages, each safe to type.
    public static func messages(_ raw: String, count: Int) -> [String] {
        guard count > 1 else { return [clean(raw)].filter { !$0.isEmpty } }
        let text = raw.replacingOccurrences(of: "(?s)<think>.*?(</think>|$)", with: "", options: .regularExpression)
            .replacingOccurrences(of: " / ", with: "\n")
        func split(_ separator: String) -> [String] {
            text.replacingOccurrences(of: separator, with: "\n", options: .regularExpression)
                .components(separatedBy: .newlines)
                .map { clean($0.replacingOccurrences(of: #"^\s*([-*•]|\d+[.)])\s+"#, with: "", options: .regularExpression)) }
                .filter { !$0.isEmpty }
        }
        var parts = split("\n")
        // If it ignored the request to use separate lines, split after sentences and emoji.
        if parts.count == 1 { parts = split(#"(?<=[.!?\p{Emoji_Presentation}])\s+"#) }
        var unique: [String] = []
        for part in parts where !unique.contains(part) { unique.append(part) }
        return Array(unique.prefix(count))
    }

    /// Makes model output safe to type into Discord as a single message.
    public static func clean(_ raw: String, maxLength: Int = 300) -> String {
        var text = raw.replacingOccurrences(
            of: "(?s)<think>.*?(</think>|$)", with: "", options: .regularExpression)
        // "@" could ping people (or @everyone).
        text = text.replacingOccurrences(of: "@", with: "")
        text = text.replacingOccurrences(of: "[\\s\\p{Cc}]+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
        for (open, close) in [("\"", "\""), ("“", "”")]
        where text.count > 2 && text.hasPrefix(open) && text.hasSuffix(close) {
            text = String(text.dropFirst().dropLast())
        }
        // A leading "/" would open Discord's command menu.
        text = String(text.drop { $0 == "/" || $0 == " " })
        guard text.count > maxLength else { return text }
        let cut = String(text.prefix(maxLength))
        if let end = cut.lastIndex(where: { ".!?".contains($0) }) { return String(cut[...end]) }
        return cut
    }
}
