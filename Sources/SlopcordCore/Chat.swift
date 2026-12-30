import Foundation

public struct ChatMessage: Equatable, Sendable, Identifiable {
    /// Discord's own message number. Newer messages always have bigger numbers.
    public let id: UInt64
    /// nil when Discord groups the message under the one above it and shows no name.
    public var author: String?
    public var text: String

    public init(id: UInt64, author: String?, text: String) {
        self.id = id
        self.author = author
        self.text = text
    }
}

public struct ChatSnapshot: Equatable, Sendable {
    public var channelID: String
    public var title: String
    public var messages: [ChatMessage]
    /// Whatever is sitting unsent in the message box.
    public var draft: String

    public init(channelID: String, title: String, messages: [ChatMessage], draft: String) {
        self.channelID = channelID
        self.title = title
        self.messages = messages
        self.draft = draft
    }
}

/// Discord labels each message row "chat-messages-<channel>-<message>".
public func parseMessageRowID(_ id: String) -> (channel: String, message: UInt64)? {
    let prefix = "chat-messages-"
    guard id.hasPrefix(prefix) else { return nil }
    let parts = id.dropFirst(prefix.count).split(separator: "-")
    guard parts.count == 2, let message = UInt64(parts[1]) else { return nil }
    return (String(parts[0]), message)
}

/// Reduces text to letters and digits, so what was typed can be compared with
/// what Discord shows after it has turned emoji and markdown into something else.
public func comparable(_ text: String) -> String {
    let noShortcodes = text.replacingOccurrences(
        of: ":[A-Za-z0-9_+~-]+:", with: "", options: .regularExpression)
    return String(noShortcodes.lowercased().unicodeScalars.filter {
        CharacterSet.alphanumerics.contains($0)
    }.map(Character.init))
}

/// Decides which messages still need an answer.
public struct ReplyTracker: Sendable {
    private var myNames: Set<String>
    private var handled: UInt64
    private var authors: [UInt64: String] = [:]
    private var awaitingEcho: [String] = []

    /// Everything already in the chat counts as handled, so old messages are never answered.
    public init(myName: String, startingFrom snapshot: ChatSnapshot) {
        myNames = [Self.key(myName)]
        handled = snapshot.messages.map(\.id).max() ?? 0
        _ = resolve(snapshot.messages)
    }

    private static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func isMine(_ message: ChatMessage) -> Bool {
        message.author.map { myNames.contains(Self.key($0)) } ?? false
    }

    /// Fills in the author of grouped messages from the message above them.
    public mutating func resolve(_ messages: [ChatMessage]) -> [ChatMessage] {
        var last: String?
        return messages.sorted { $0.id < $1.id }.map { message in
            var message = message
            message.author = message.author ?? authors[message.id] ?? last
            last = message.author
            if let author = message.author { authors[message.id] = author }
            return message
        }
    }

    /// New messages from other people that came after my last message.
    public mutating func pending(in messages: [ChatMessage]) -> [ChatMessage] {
        let new = resolve(messages).filter { $0.id > handled }
        // The first new message matching something we just typed is ours. If it shows
        // up under a name we didn't know (a server nickname), learn that name,
        // otherwise the app would end up answering itself.
        for message in new {
            guard let i = awaitingEcho.firstIndex(of: comparable(message.text)) else { continue }
            awaitingEcho.remove(at: i)
            if let author = message.author { myNames.insert(Self.key(author)) }
        }
        if let mine = new.last(where: isMine) { handled = max(handled, mine.id) }
        return new.filter { $0.id > handled && $0.author != nil && !isMine($0) && !$0.text.isEmpty }
    }

    public mutating func markHandled(upTo id: UInt64) { handled = max(handled, id) }

    public mutating func willSend(_ text: String) {
        let text = comparable(text)
        if !text.isEmpty { awaitingEcho.append(text) }
    }
}
