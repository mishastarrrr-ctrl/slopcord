import XCTest
@testable import SlopcordCore

final class CoreTests: XCTestCase {
    func msg(_ id: UInt64, _ author: String?, _ text: String) -> ChatMessage {
        ChatMessage(id: id, author: author, text: text)
    }

    func testRowIDs() {
        let row = parseMessageRowID("chat-messages-123-1322222222222222222")
        XCTAssertEqual(row?.channel, "123")
        XCTAssertEqual(row?.message, 1322222222222222222)
        XCTAssertNil(parseMessageRowID("message-content-1"))
        XCTAssertNil(parseMessageRowID("chat-messages-123"))
    }

    func testAnswersWhatIsWaitingButNotWhatIAnswered() {
        var t = ReplyTracker(myName: "Me")
        let answered = [msg(1, "bob", "hi"), msg(2, " me ", "yo")]
        XCTAssertEqual(t.pending(in: answered), [])
        XCTAssertEqual(t.pending(in: answered + [msg(3, "bob", "sup")]).map(\.id), [3])
    }

    func testMessageArrivingWhileTypingStillGetsAnswered() {
        var t = ReplyTracker(myName: "me")
        XCTAssertEqual(t.pending(in: [msg(1, "bob", "hi")]).map(\.id), [1])
        t.markHandled(upTo: 1)
        t.willSend("Arr!")
        let chat = [msg(1, "bob", "hi"), msg(2, nil, "u there?"), msg(3, "me", "Arr!")]
        XCTAssertEqual(t.pending(in: chat).map(\.id), [2])
        XCTAssertEqual(t.pending(in: chat + [msg(4, "me", "typed by hand")]), [])
    }

    func testUnsentNumberAheadOfServerClockDoesNotHideReplies() {
        var t = ReplyTracker(myName: "me")
        XCTAssertEqual(t.pending(in: [msg(900, "me", "yo"), msg(800, "bob", "hey")]).map(\.id), [800])
    }

    func testGroupedMessagesInheritAuthor() {
        var t = ReplyTracker(myName: "me")
        XCTAssertEqual(t.pending(in: [msg(1, "bob", "hi"), msg(2, nil, "there")]).map(\.author), ["bob", "bob"])
        // Still known after the named message scrolls out of view.
        XCTAssertEqual(t.pending(in: [msg(2, nil, "there"), msg(3, nil, "hm")]).map(\.author), ["bob", "bob"])
    }

    func testUnknownAuthorIsNeverAnswered() {
        var t = ReplyTracker(myName: "me")
        XCTAssertEqual(t.pending(in: [msg(2, nil, "who said this")]), [])
    }

    func testAnsweringManuallyCancelsReply() {
        var t = ReplyTracker(myName: "me")
        XCTAssertEqual(t.pending(in: [msg(1, "bob", "hi")]).count, 1)
        XCTAssertEqual(t.pending(in: [msg(1, "bob", "hi"), msg(2, "me", "hey")]), [])
    }

    func testNeverAnswersItselfUnderAnUnknownNickname() {
        var t = ReplyTracker(myName: "me")
        t.willSend("Arr, hello! 😂")
        let echo = [msg(5, "ServerNick", "Arr, hello! :joy:")]
        XCTAssertEqual(t.pending(in: echo), [])
        XCTAssertEqual(t.pending(in: echo + [msg(6, "ServerNick", "typed by hand")]), [])
        // Someone copying us afterwards is still someone else.
        let copy = echo + [msg(6, "ServerNick", "typed by hand"), msg(7, "bob", "Arr, hello!")]
        XCTAssertEqual(t.pending(in: copy).map(\.id), [7])
    }

    func testPromptShape() {
        let history = [msg(1, "me", "a"), msg(2, "bob", "b"), msg(3, "bob", "c"), msg(4, "me", "d"), msg(5, "amy", "e")]
        let p = Prompt.build(character: "X", history: history, isMine: { $0.author == "me" })
        XCTAssertEqual(p.map(\.role), ["system", "user", "assistant", "user"])
        XCTAssertEqual(p[1].content, "bob: b\nbob: c")
        XCTAssertEqual(p[3].content, "amy: e")
        let dm = Prompt.build(character: "X", history: [msg(2, "bob", "b")], isMine: { _ in false })
        XCTAssertEqual(dm[1].content, "b")
    }

    func testAdmitsBeingAIOnlyWhenAsked() {
        for text in ["are you a bot lol", "wait is this AI??", "ur a bot"] {
            XCTAssertTrue(Prompt.asksIfAI(text), text)
        }
        for text in ["what did you say", "is this the bottom", "you said that already"] {
            XCTAssertFalse(Prompt.asksIfAI(text), text)
        }
        let p = Prompt.build(character: "X", history: [msg(1, "bob", "are you a bot")], isMine: { _ in false })
        XCTAssertTrue(p[0].content.hasSuffix(Prompt.admitAI))
    }

    func testClean() {
        XCTAssertEqual(Prompt.clean("<think>hm</think>\n\"hello\nthere\""), "hello there")
        XCTAssertEqual(Prompt.clean("hey @everyone"), "hey everyone")
        XCTAssertEqual(Prompt.clean("/nick bob"), "nick bob")
        XCTAssertEqual(Prompt.clean("“Arr!”"), "Arr!")
        XCTAssertEqual(Prompt.clean("One. " + String(repeating: "a", count: 400)), "One.")
        XCTAssertEqual(Prompt.clean("👨‍👩‍👧 hi"), "👨‍👩‍👧 hi")
    }

    static let bobTexts = [
        "yo u playing tn", "bruh im so tired rn", "nah thats crazy 😭", "u gotta see this fr", "bruh what 😭",
        "idk maybe later", "thats actually insane fr", "yo wya", "im eating rn", "bruh u dont even know",
        "nah im good", "idk ask sam fr",
    ]

    func bob() -> Style {
        var memory = StyleMemory()
        XCTAssertTrue(memory.learn(from: Self.bobTexts.enumerated().map { msg(UInt64($0 + 1), "Bob", $1) }))
        return memory.style(of: "bob")
    }

    func testLearnsVocabularyAndHabits() {
        let style = bob()
        XCTAssertEqual(style.messageCount, 12)
        for word in ["bruh", "fr", "rn", "nah", "u"] { XCTAssertTrue(style.words.contains(word), "\(style.words)") }
        XCTAssertEqual(style.openers.first, "bruh")
        XCTAssertEqual(style.emoji, ["😭"])
        XCTAssertFalse(style.topics.contains("thats"))
        XCTAssertTrue(style.habits.contains("writes in all lowercase"))
    }

    func testAppliesHabits() {
        XCTAssertEqual(bob().apply(to: "You're crazy, I don't know what you want right now."),
                       "youre crazy idk what u want rn")
        // Nothing learned means nothing changed.
        XCTAssertEqual(StyleMemory().style(of: "amy").apply(to: "Hello, you."), "Hello, you.")
    }

    func testSpotsParroting() {
        XCTAssertTrue(Style.isParroting("Bros i failed my math test!", of: "bro i failed my math test 😭"))
        XCTAssertFalse(Style.isParroting("bruh that sucks bro", of: "bro i failed my math test 😭"))
        XCTAssertFalse(Style.isParroting("nah", of: "nah u good"))
    }

    func testMemoryDoesNotCountTwiceAndForgets() throws {
        var memory = StyleMemory()
        let hi = msg(1, "Bob", "hi")
        XCTAssertTrue(memory.learn(from: [hi]))
        XCTAssertFalse(memory.learn(from: [hi]))
        let saved = try JSONDecoder().decode(StyleMemory.self, from: JSONEncoder().encode(memory))
        XCTAssertEqual(saved, memory)
        XCTAssertTrue(memory.learn(from: (1...600).map { msg(UInt64($0), "Bob", "m\($0)") }))
        XCTAssertEqual(memory.style(of: "Bob").messageCount, 500)
        XCTAssertFalse(memory.learn(from: [msg(5, "Bob", "m5")]))
        memory.forget("BOB")
        XCTAssertEqual(memory.style(of: "Bob").messageCount, 0)
    }

    func testCopyPrompt() throws {
        let p = Prompt.build(copying: bob(), messages: 3, history: [msg(99, "Bob", "wyd tn")], isMine: { _ in false })
        XCTAssertTrue(p[0].content.contains("bruh what 😭"))
        XCTAssertEqual(p[1].content, "wyd tn")
        if let path = ProcessInfo.processInfo.environment["PROMPT_OUT"] {
            try p[0].content.write(toFile: path, atomically: true, encoding: .utf8)
        }
    }

    /// A message number for something sent this many seconds after the start.
    func at(_ seconds: Double) -> UInt64 { UInt64(1_000_000_000 + seconds * 1000) << 22 }

    func testLearnsRhythm() {
        var memory = StyleMemory()
        // Three in a row, three in a row, then two, with two seconds between messages.
        let times: [Double] = [0, 2, 4, 100, 102, 104, 300, 302]
        _ = memory.learn(from: times.map { msg(at($0), "Bob", "msg \($0)") })
        let style = memory.style(of: "Bob")
        XCTAssertEqual(style.bursts, [3, 3, 2])
        XCTAssertEqual(style.burstPause, 2, accuracy: 0.01)
        XCTAssertTrue(style.habits.contains("sends about 3 messages in a row"), "\(style.habits)")
        XCTAssertTrue((2...3).contains(style.messagesToSend()))
        XCTAssertEqual(StyleMemory().style(of: "amy").messagesToSend(), 1)
    }

    func testLearnsTopicsAndOpinions() {
        var memory = StyleMemory()
        let texts = ["minecraft is the best game", "wanna play minecraft tn", "i hate math so much",
                     "math test tomorrow", "bruh what", "bruh ok"]
        _ = memory.learn(from: texts.enumerated().map { msg(at(Double($0) * 100), "Bob", $1) })
        let style = memory.style(of: "Bob")
        XCTAssertTrue(style.topics.contains("minecraft"), "\(style.topics)")
        XCTAssertTrue(style.topics.contains("math"), "\(style.topics)")
        XCTAssertFalse(style.topics.contains("bruh"))
        XCTAssertEqual(style.opinions, ["minecraft is the best game", "i hate math so much"])
        XCTAssertEqual(style.said(about: "did u do the math homework"), ["math test tomorrow", "i hate math so much"])
        XCTAssertEqual(style.said(about: "hi"), [])
    }

    func testSplitsIntoMessages() {
        XCTAssertEqual(Prompt.messages("1. bruh\n2. no way\n\n3. fr", count: 3), ["bruh", "no way", "fr"])
        XCTAssertEqual(Prompt.messages("bruh! no way. fr", count: 2), ["bruh!", "no way."])
        XCTAssertEqual(Prompt.messages("bruh\nno way", count: 1), ["bruh no way"])
        XCTAssertEqual(Prompt.messages("ikr that sucks 😭 rn bruh 💀", count: 3), ["ikr that sucks 😭", "rn bruh 💀"])
        XCTAssertEqual(Prompt.messages("lol\nlol", count: 3), ["lol"])
        XCTAssertEqual(Prompt.messages(" \n ", count: 2), [])
    }
}
