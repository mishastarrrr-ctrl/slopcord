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
    private var handled: UInt64 = 0
    private var authors: [UInt64: String] = [:]
    private var awaitingEcho: [String] = []
    private var typedByApp: Set<String> = []

    public init(myName: String) { myNames = [Self.key(myName)] }

    public static func key(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public func isMine(_ message: ChatMessage) -> Bool {
        message.author.map { myNames.contains(Self.key($0)) } ?? false
    }

    /// Fills in the author of grouped messages from the message above them.
    public mutating func resolve(_ messages: [ChatMessage]) -> [ChatMessage] {
        var last: String?
        return messages.map { message in
            var message = message
            message.author = message.author ?? authors[message.id] ?? last
            last = message.author
            if let author = message.author { authors[message.id] = author }
            return message
        }
    }

    /// Messages from other people that nobody has answered yet, oldest first.
    /// `messages` must be in the order Discord shows them.
    public mutating func pending(in messages: [ChatMessage]) -> [ChatMessage] {
        let all = resolve(messages)
        // The first new message matching something we just typed is ours. If it shows
        // up under a name we didn't know (a server nickname), learn that name,
        // otherwise the app would end up answering itself.
        for message in all where message.id > handled {
            guard let i = awaitingEcho.firstIndex(of: comparable(message.text)) else { continue }
            awaitingEcho.remove(at: i)
            if let author = message.author { myNames.insert(Self.key(author)) }
        }
        // Something you typed yourself answers everything above it. Something the app typed
        // doesn't: a message may have come in while it was typing, and that still needs a reply.
        let myLast = all.lastIndex { isMine($0) && !typedByApp.contains(comparable($0.text)) }
        return all[(myLast.map { $0 + 1 } ?? 0)...].filter {
            $0.id > handled && $0.author != nil && !isMine($0) && !$0.text.isEmpty
        }
    }

    public mutating func markHandled(upTo id: UInt64) { handled = max(handled, id) }

    public mutating func willSend(_ text: String) {
        let text = comparable(text)
        guard !text.isEmpty else { return }
        awaitingEcho.append(text)
        typedByApp.insert(text)
    }
}
