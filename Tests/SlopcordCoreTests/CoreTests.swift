import XCTest
@testable import SlopcordCore

final class CoreTests: XCTestCase {
    func chat(_ messages: [ChatMessage]) -> ChatSnapshot {
        ChatSnapshot(channelID: "1", title: "Message @bob", messages: messages, draft: "")
    }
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

    func testIgnoresOldMessagesAndMyOwn() {
        let old = [msg(1, "bob", "hi")]
        var t = ReplyTracker(myName: "Me", startingFrom: chat(old))
        XCTAssertEqual(t.pending(in: old), [])
        XCTAssertEqual(t.pending(in: old + [msg(2, " me ", "yo")]), [])
        XCTAssertEqual(t.pending(in: old + [msg(2, "me", "yo"), msg(3, "bob", "sup")]).map(\.id), [3])
    }

    func testGroupedMessagesInheritAuthor() {
        var t = ReplyTracker(myName: "me", startingFrom: chat([msg(1, "bob", "hi")]))
        XCTAssertEqual(t.pending(in: [msg(1, "bob", "hi"), msg(2, nil, "there")]).map(\.author), ["bob"])
        // Still known after the named message scrolls out of view.
        XCTAssertEqual(t.pending(in: [msg(2, nil, "there"), msg(3, nil, "hm")]).map(\.author), ["bob", "bob"])
    }

    func testUnknownAuthorIsNeverAnswered() {
        var t = ReplyTracker(myName: "me", startingFrom: chat([]))
        XCTAssertEqual(t.pending(in: [msg(2, nil, "who said this")]), [])
    }

    func testAnsweringManuallyCancelsReply() {
        var t = ReplyTracker(myName: "me", startingFrom: chat([]))
        XCTAssertEqual(t.pending(in: [msg(1, "bob", "hi")]).count, 1)
        XCTAssertEqual(t.pending(in: [msg(1, "bob", "hi"), msg(2, "me", "hey")]), [])
    }

    func testNeverAnswersItselfUnderAnUnknownNickname() {
        var t = ReplyTracker(myName: "me", startingFrom: chat([]))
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

    func testPullProgress() throws {
        XCTAssertEqual(try Ollama.pullProgress(line: #"{"status":"x","total":200,"completed":50}"#), 0.25)
        XCTAssertNil(try Ollama.pullProgress(line: #"{"status":"success"}"#))
        XCTAssertThrowsError(try Ollama.pullProgress(line: #"{"error":"nope"}"#))
    }

    /// Runs only when SLOPCORD_OLLAMA_URL points at an Ollama that has gemma3:1b.
    func testRealOllama() async throws {
        guard let url = ProcessInfo.processInfo.environment["SLOPCORD_OLLAMA_URL"] else {
            throw XCTSkip("SLOPCORD_OLLAMA_URL not set")
        }
        let ollama = Ollama(base: URL(string: url)!)
        let installed = try await ollama.installedModels()
        XCTAssertTrue(installed.contains("gemma3:1b"), "\(installed)")
        for text in ["yo whats up", "are you a bot lol"] {
            let prompt = Prompt.build(
                character: "You are a grumpy old pirate.", history: [msg(1, "bob", text)], isMine: { _ in false })
            let reply = try await ollama.reply(model: "gemma3:1b", messages: prompt)
            print("REPLY to \(text): \(reply)")
            XCTAssertFalse(reply.isEmpty)
        }
        try await ollama.unload(model: "gemma3:1b")
        do {
            _ = try await ollama.reply(model: "missing", messages: [])
            XCTFail("expected an error")
        } catch { print("ERROR TEXT: \(error.localizedDescription)") }
    }
}
