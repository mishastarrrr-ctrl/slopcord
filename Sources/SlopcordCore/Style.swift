import Foundation

/// The messages each person has sent, so their way of texting can be copied.
public struct StyleMemory: Codable, Equatable, Sendable {
    struct Sample: Codable, Equatable, Sendable {
        let id: UInt64
        let text: String
    }
    static let maxPerPerson = 500
    var people: [String: [Sample]] = [:]

    public init() {}

    /// Returns true if there was anything new to learn.
    public mutating func learn(from messages: [ChatMessage]) -> Bool {
        var changed = false
        for message in messages where !message.text.isEmpty {
            guard let author = message.author else { continue }
            let key = ReplyTracker.key(author)
            var samples = people[key] ?? []
            if samples.contains(where: { $0.id == message.id }) { continue }
            // Something older than everything kept was already dropped for space.
            if samples.count >= Self.maxPerPerson, let oldest = samples.first, message.id < oldest.id { continue }
            samples.append(Sample(id: message.id, text: message.text))
            samples.sort { $0.id < $1.id }
            people[key] = samples.suffix(Self.maxPerPerson)
            changed = true
        }
        return changed
    }

    public mutating func forget(_ name: String) { people[ReplyTracker.key(name)] = nil }

    public func style(of name: String) -> Style {
        Style(name: name, messages: (people[ReplyTracker.key(name)] ?? []).map(\.text))
    }
}

/// How one person texts, worked out by counting rather than by AI.
public struct Style: Equatable, Sendable {
    public let name: String
    public let messageCount: Int
    public private(set) var words: [String] = []
    public private(set) var phrases: [String] = []
    public private(set) var openers: [String] = []
    public private(set) var emoji: [String] = []
    /// One line per habit, such as "never uses capital letters".
    public private(set) var habits: [String] = []
    public private(set) var examples: [String] = []

    private var lowercase = false
    private var noFinalPeriod = false
    private var noCommas = false
    private var noApostrophes = false
    private var swaps: [(full: String, short: String)] = []

    public static func == (a: Style, b: Style) -> Bool {
        a.name == b.name && a.messageCount == b.messageCount && a.habits == b.habits && a.words == b.words
            && a.phrases == b.phrases && a.openers == b.openers && a.emoji == b.emoji && a.examples == b.examples
    }

    private static let common = Set("""
    a about after all also am an and any are as at back be because been but by can come could did do does doing \
    don't for from get go going good got had has have he her here him his how i i'm if in into is it it's its just \
    know like make me more my no not now of on one or our out over see she should so some take than that that's the \
    their them then there these they think this time to too up us very want was we well were what when where which \
    who why will with would yeah yes you your
    """.split(separator: " ").map(String.init))

    /// Shorthand to use in place of the full form, if that's what the person does.
    private static let shorthand: [(full: String, short: String)] = [
        ("i don't know", "idk"), ("to be honest", "tbh"), ("not gonna lie", "ngl"), ("right now", "rn"),
        ("oh my god", "omg"), ("going to", "gonna"), ("want to", "wanna"), ("got to", "gotta"), ("kind of", "kinda"),
        ("because", "bc"), ("because", "cuz"), ("because", "cause"), ("though", "tho"), ("through", "thru"),
        ("please", "pls"), ("people", "ppl"), ("okay", "ok"), ("okay", "k"), ("your", "ur"), ("you're", "ur"),
        ("you", "u"), ("are", "r"), ("with", "w"), ("really", "rly"), ("probably", "prob"), ("yes", "yea"),
        ("yes", "yeah"), ("yes", "ye"), ("something", "smth"), ("thanks", "thx"), ("thanks", "ty"),
    ]

    private static let emojiPattern =
        #":[A-Za-z0-9_+~-]+:|[\p{Emoji_Presentation}\x{2764}\x{263A}](\x{FE0F}|\x{200D}|[\x{1F3FB}-\x{1F3FF}]|\p{Emoji_Presentation})*"#

    private static func matches(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
            .compactMap { Range($0.range, in: text).map { String(text[$0]) } }
    }

    private static func count(_ phrase: String, in tokens: [[String]]) -> Int {
        let parts = phrase.split(separator: " ").map(String.init)
        return tokens.reduce(0) { sum, words in
            guard words.count >= parts.count else { return sum }
            return sum + (0...(words.count - parts.count)).filter { Array(words[$0..<($0 + parts.count)]) == parts }.count
        }
    }

    /// The most frequent items used at least twice, most used first.
    private static func top(_ items: [String], _ limit: Int) -> [String] {
        let counts = Dictionary(items.map { ($0, 1) }, uniquingKeysWith: +).filter { $0.value > 1 }
        return counts.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(limit).map(\.key)
    }

    init(name: String, messages: [String]) {
        self.name = name
        messageCount = messages.count
        guard !messages.isEmpty else { return }

        let plain = messages.map {
            $0.replacingOccurrences(of: #"https?://\S+"#, with: " ", options: .regularExpression)
                .replacingOccurrences(of: "’", with: "'")
        }
        let wordy = plain.map { $0.replacingOccurrences(of: Self.emojiPattern, with: " ", options: .regularExpression) }
            .filter { $0.contains(where: \.isLetter) }
        let tokens = wordy.map { Self.matches(#"[\p{L}\p{N}]+('[\p{L}]+)*"#, in: $0.lowercased()) }

        words = Self.top(tokens.flatMap { $0 }.filter { !Self.common.contains($0) }, 15)
        let pairs = [2, 3].flatMap { size in
            tokens.flatMap { words in
                words.count < size ? [] : (0...(words.count - size)).map { Array(words[$0..<($0 + size)]) }
            }
        }
        phrases = Self.top(pairs.filter { !$0.allSatisfy(Self.common.contains) }.map { $0.joined(separator: " ") }, 8)
        openers = Self.top(tokens.filter { $0.count > 1 }.compactMap(\.first), 4)
        emoji = Self.top(plain.flatMap { Self.matches(Self.emojiPattern, in: $0) }, 5)

        // Recent messages, skipping repeats, as examples for the AI to copy.
        var seen = Set<String>()
        examples = Array(plain.reversed().filter { $0.count <= 160 && $0.contains(where: \.isLetter) && seen.insert($0.lowercased()).inserted }
            .prefix(8).reversed())

        guard !wordy.isEmpty else { return }
        func share(_ test: (String) -> Bool) -> Double { Double(wordy.filter(test).count) / Double(wordy.count) }
        func ends(_ marks: String) -> (String) -> Bool {
            { $0.trimmingCharacters(in: .whitespaces).last.map(marks.contains) ?? false }
        }
        // A handful of messages is too little to say someone "never" does something.
        let enough = wordy.count >= 5
        let length = tokens.map(\.count).sorted()[tokens.count / 2]
        habits.append("usually writes about \(length) word\(length == 1 ? "" : "s") per message")
        if enough {
            lowercase = share { $0 == $0.lowercased() } >= 0.7
            if lowercase { habits.append("writes in all lowercase") }
            if share({ $0.count > 3 && $0 == $0.uppercased() }) >= 0.2 { habits.append("often WRITES IN CAPS") }
            noFinalPeriod = share { $0.trimmingCharacters(in: .whitespaces).hasSuffix(".") } < 0.15
            if noFinalPeriod { habits.append("doesn't end messages with a period") }
            noCommas = wordy.count >= 10 && share { $0.contains(",") } < 0.05
            if noCommas { habits.append("doesn't use commas") }
            let bare = Set(["im", "dont", "cant", "thats", "didnt", "ive", "whats", "doesnt", "isnt", "youre", "wont"])
            let without = tokens.joined().filter(bare.contains).count
            noApostrophes = without > tokens.joined().filter { $0.contains("'") }.count
            if noApostrophes { habits.append("leaves out apostrophes (dont, im)") }
        }
        if share(ends("!")) >= 0.2 { habits.append("uses exclamation marks a lot") }
        if share({ $0.contains("...") || $0.contains("…") }) >= 0.15 { habits.append("trails off with ...") }
        if share({ $0.range(of: #"(\p{L})\1\1"#, options: .regularExpression) != nil }) >= 0.1 {
            habits.append("stretches words like soooo")
        }

        for pair in Self.shorthand {
            let short = Self.count(pair.short, in: tokens)
            guard short > 1, short > Self.count(pair.full, in: tokens) else { continue }
            // Where there are several options, use their favourite.
            if let i = swaps.firstIndex(where: { $0.full == pair.full }) {
                if short > Self.count(swaps[i].short, in: tokens) { swaps[i] = pair }
            } else {
                swaps.append(pair)
            }
        }
    }

    /// Small AIs drift back to neat English, so the clearest habits are enforced here.
    public func apply(to reply: String) -> String {
        // It sometimes copies the example list's layout; the first item is the actual reply.
        var text = (reply.components(separatedBy: " / ").first ?? reply).replacingOccurrences(of: "’", with: "'")
        for (full, short) in swaps {
            text = text.replacingOccurrences(
                of: #"(?<![\p{L}\p{N}'])"# + NSRegularExpression.escapedPattern(for: full) + #"(?![\p{L}\p{N}'])"#,
                with: short, options: [.regularExpression, .caseInsensitive])
        }
        if lowercase { text = text.lowercased() }
        if noApostrophes {
            text = text.replacingOccurrences(of: #"(?<=\p{L})'(?=\p{L})"#, with: "", options: .regularExpression)
        }
        if noCommas { text = text.replacingOccurrences(of: #",(?=\s)"#, with: "", options: .regularExpression) }
        if noFinalPeriod, text.hasSuffix("."), !text.hasSuffix("..") { text.removeLast() }
        return text
    }

    /// True when a reply is mostly the other person's own message sent back.
    public static func isParroting(_ reply: String, of message: String) -> Bool {
        if comparable(reply) == comparable(message) { return true }
        func words(_ text: String) -> Set<String> {
            Set(text.split(separator: " ").map { comparable(String($0)) }.filter { !$0.isEmpty })
        }
        let mine = words(reply)
        return mine.count >= 3 && Double(mine.intersection(words(message)).count) / Double(mine.count) >= 0.75
    }

    /// Instructions that make the AI text like this person.
    var instructions: String {
        var lines = [
            "You are chatting on Discord with your friend \(name), and you text just like \(name). Text exactly the way "
                + "\(name) does: their words, slang, spelling, length and mood.",
        ]
        if !habits.isEmpty { lines.append("How \(name) texts:\n" + habits.map { "- " + $0 }.joined(separator: "\n")) }
        for (label, items) in [
            ("Words they use a lot", words), ("Phrases they use", phrases),
            ("They often start with", openers), ("Emoji they use", emoji),
        ] where !items.isEmpty {
            lines.append("\(label): " + items.joined(separator: ", "))
        }
        if !examples.isEmpty {
            lines.append("Examples of the style (don't copy them): " + examples.joined(separator: " / "))
        }
        lines.append("Reply to \(name)'s newest message with your own answer or opinion, one short message, using "
            + "\(name)'s words and slang. Never send \(name)'s message back. Write only the message itself.")
        return lines.joined(separator: "\n\n")
    }
}
