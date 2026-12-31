import Foundation
#if canImport(NaturalLanguage)
import NaturalLanguage
#endif

/// The messages each person has sent, so their way of texting can be copied.
public struct StyleMemory: Codable, Equatable, Sendable {
    struct Sample: Codable, Equatable, Sendable {
        let id: UInt64
        let text: String
        /// Discord's message numbers contain the time the message was sent, in milliseconds.
        var seconds: Double { Double(id >> 22) / 1000 }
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
        Style(name: name, samples: people[ReplyTracker.key(name)] ?? [])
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
    public private(set) var topics: [String] = []
    /// Messages where they say what they like, hate or think.
    public private(set) var opinions: [String] = []
    /// How many messages they sent in a row, each time they wrote.
    public private(set) var bursts: [Int] = []
    /// Seconds they usually leave between messages sent in a row.
    public private(set) var burstPause = 1.5
    private var past: [String] = []

    private var lowercase = false
    private var noFinalPeriod = false
    private var noCommas = false
    private var noApostrophes = false
    private var swaps: [(full: String, short: String)] = []

    public static func == (a: Style, b: Style) -> Bool {
        a.name == b.name && a.messageCount == b.messageCount && a.habits == b.habits && a.words == b.words
            && a.phrases == b.phrases && a.openers == b.openers && a.emoji == b.emoji && a.examples == b.examples
            && a.topics == b.topics && a.opinions == b.opinions && a.bursts == b.bursts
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

    /// Words that are frequent in chats but aren't something you talk about.
    private static let notTopics = Set("""
    arent cant couldnt didnt doesnt dont hes ill isnt ive shes shouldnt thats theres theyre wasnt whats wont wouldnt \
    youre actually always anyone anything bro bruh crazy day dude everyone everything fine fr guess guy guys insane kinda \
    later literally lmao lmfao lol lot maybe nah never nothing nvm omg people really right said same say someone \
    something still stuff sure tell thing things though thought today tomorrow tonight wait way whatever won wya wyd yo
    """.split(separator: " ").map(String.init)).union(shorthand.map(\.short))

    private static let opinionPattern = #"(?i)\b(i|we) (\w+ )?(love|hate|like|prefer|think|want|need|miss|cant stand|can't stand)\b"#
        + #"|\b(best|worst|favou?rite|overrated|underrated|sucks?|trash|mid|goated|boring|amazing|better than|worse than)\b"#

    /// Words in a message that could be a topic.
    private static func topicWords(_ text: String) -> Set<String> {
        Set(matches(#"[\p{L}\p{N}]+('[\p{L}]+)*"#, in: text.lowercased()).filter {
            $0.count >= 3 && !common.contains($0) && !notTopics.contains($0)
        })
    }

    /// Of these words, the ones used as a noun or a name. Only macOS can tell; elsewhere all are kept.
    private static func nouns(_ words: Set<String>, in text: String) -> Set<String> {
        #if canImport(NaturalLanguage)
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = text
        var found = Set<String>()
        tagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .lexicalClass,
                             options: [.omitPunctuation, .omitWhitespace]) { tag, range in
            // Slang and game names are often marked as "other word".
            if tag == .noun || tag == .otherWord { found.insert(text[range].lowercased()) }
            return true
        }
        return words.intersection(found)
        #else
        return words
        #endif
    }

    private mutating func learnTopics(_ plain: [String]) {
        topics = Self.top(plain.flatMap { Array(Self.nouns(Self.topicWords($0), in: $0)) }, 10)
        var seen = Set<String>()
        opinions = Array(plain.reversed().filter {
            $0.count <= 160 && $0.range(of: Self.opinionPattern, options: .regularExpression) != nil
                && seen.insert($0.lowercased()).inserted
        }.prefix(6).reversed())
        past = plain
    }

    private mutating func learnRhythm(_ samples: [StyleMemory.Sample]) {
        var pauses: [Double] = [], last: Double?
        for time in samples.map(\.seconds) {
            if let last, time - last <= 20 {
                bursts[bursts.count - 1] += 1
                pauses.append(time - last)
            } else {
                bursts.append(1)
            }
            last = time
        }
        guard bursts.count >= 3 else {
            bursts = []
            return
        }
        // Kept between half a second and three seconds, so replies don't drag.
        if !pauses.isEmpty { burstPause = min(max(pauses.sorted()[pauses.count / 2], 0.5), 3) }
        let average = Double(samples.count) / Double(bursts.count)
        if average >= 1.5 { habits.append("sends about \(Int(average.rounded())) messages in a row") }
    }

    /// How many messages to send this time, picked from how many they really send.
    public func messagesToSend() -> Int { min(bursts.randomElement() ?? 1, 4) }

    /// What they've said before about whatever this message is about, best match first.
    func said(about message: String) -> [String] {
        let subject = Self.topicWords(message)
        guard !subject.isEmpty else { return [] }
        var seen: Set<String> = [comparable(message)]
        var found: [(text: String, shared: Int, age: Int)] = []
        for (age, text) in past.reversed().enumerated() where text.count <= 160 {
            let shared = Self.topicWords(text).intersection(subject).count
            if shared > 0, seen.insert(comparable(text)).inserted { found.append((text, shared, age)) }
        }
        found.sort { $0.shared == $1.shared ? $0.age < $1.age : $0.shared > $1.shared }
        return found.prefix(4).map(\.text)
    }

    init(name: String, samples: [StyleMemory.Sample]) {
        self.name = name
        let messages = samples.map(\.text)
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

        learnTopics(plain)
        defer { learnRhythm(samples) }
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
    func instructions(replyingTo message: String, messages count: Int) -> String {
        var lines = [
            "You are chatting on Discord with your friend \(name), and you text just like \(name). Text exactly the way "
                + "\(name) does: their words, slang, spelling, length and mood.",
        ]
        if !habits.isEmpty { lines.append("How \(name) texts:\n" + habits.map { "- " + $0 }.joined(separator: "\n")) }
        for (label, items) in [
            ("Words they use a lot", words), ("Phrases they use", phrases),
            ("They often start with", openers), ("Emoji they use", emoji),
            ("Topics they talk about", topics),
        ] where !items.isEmpty {
            lines.append("\(label): " + items.joined(separator: ", "))
        }
        if !examples.isEmpty {
            lines.append("Examples of the style (don't copy them): " + examples.joined(separator: " / "))
        }
        if !opinions.isEmpty {
            lines.append("\(name)'s opinions, which you share: " + opinions.joined(separator: " / "))
        }
        let said = said(about: message)
        if !said.isEmpty { lines.append("What \(name) said about this before: " + said.joined(separator: " / ")) }
        let size = count == 1 ? "one short message" : "split into \(count) very short messages, one per line"
        lines.append("Reply to \(name)'s newest message with your own answer or opinion, \(size), using "
            + "\(name)'s words and slang. Never send \(name)'s message back. Write only the \(count == 1 ? "message itself" : "\(count) lines").")
        return lines.joined(separator: "\n\n")
    }
}
