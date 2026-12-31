import AppKit
import ApplicationServices
import SlopcordCore

/// One element on screen, as macOS's Accessibility system describes it.
struct AXNode {
    let element: AXUIElement

    func value(_ name: String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success else { return nil }
        return result
    }
    func string(_ name: String) -> String { value(name) as? String ?? "" }
    func node(_ name: String) -> AXNode? {
        guard let v = value(name), CFGetTypeID(v) == AXUIElementGetTypeID() else { return nil }
        return AXNode(element: v as! AXUIElement)
    }
    var children: [AXNode] { (value("AXChildren") as? [AXUIElement] ?? []).map(AXNode.init) }
    var role: String { string("AXRole") }
    var domID: String { string("AXDOMIdentifier") }

    /// Visits this element and everything inside it, top to bottom.
    /// Return false from `visit` to skip an element's insides, or set `stop` to finish early.
    func walk(limit: Int = 8000, _ visit: (AXNode, inout Bool) -> Bool) {
        var stack = [self], seen = 0, stop = false
        while let node = stack.popLast(), !stop, seen < limit {
            seen += 1
            if visit(node, &stop) { stack.append(contentsOf: node.children.reversed()) }
        }
    }

    /// The visible text inside this element. Emoji are pictures, so their names are used.
    var text: String {
        var out = ""
        walk { node, _ in
            switch node.role {
            case "AXStaticText":
                out += node.string("AXValue")
                return false
            case "AXImage":
                let name = [node.string("AXDescription"), node.string("AXTitle")].first { !$0.isEmpty }
                if let name { out += " \(name) " }
                return false
            default:
                return true
            }
        }
        return out.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }
}

enum ScreenError: LocalizedError {
    case draftInBox, movedAway, typingFailed, notSent

    var errorDescription: String? {
        switch self {
        case .draftInBox: "You have an unsent message in Discord."
        case .movedAway: "Discord lost focus or the chat changed while typing, so the message was not sent."
        case .typingFailed: "What ended up in the message box didn't match the reply, so it was not sent."
        case .notSent: "The reply was typed, but Discord didn't send it."
        }
    }
}

/// Reads the open Discord chat and types into it. Everything goes through the
/// Discord window on screen; there is no Discord login, token or API involved.
actor DiscordScreen {
    private static let bundleIDs = ["com.hnc.Discord", "com.hnc.DiscordPTB", "com.hnc.DiscordCanary"]
    private static let messagesToRead = 50

    private var list: AXNode?
    private var box: AXNode?
    private var cache: [UInt64: ChatMessage] = [:]
    private var unconfirmed: [UInt64: ChatMessage] = [:]

    private func discord() -> NSRunningApplication? {
        Self.bundleIDs.lazy.compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }.first
    }

    private func root(_ app: NSRunningApplication) -> AXNode {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(element, 2)
        return AXNode(element: element)
    }

    /// Finds the message list and message box, which only needs redoing when the chat changes.
    private func locate(in root: AXNode) {
        // Discord doesn't describe its window to other apps until one asks.
        AXUIElementSetAttributeValue(root.element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        list = nil
        box = nil
        root.walk { node, stop in
            if parseMessageRowID(node.domID) != nil {
                if list == nil { list = node.node("AXParent") }
                return false
            }
            if node.role == "AXTextArea" {
                // The first one after the message list is the chat's message box.
                if list != nil { box = node; stop = true }
                return false
            }
            return node.role != "AXMenuBar"
        }
    }

    private func boxText() -> String {
        guard let box else { return "" }
        let text = box.string("AXValue")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}\u{200B}")))
        // An empty box can report its grey hint, like "Message @bob", as if it were typed.
        let hints = [box.string("AXDescription"), box.string("AXPlaceholderValue")]
        return hints.contains(text) ? "" : text
    }

    /// True when Discord's window is hidden, minimized, or completely behind another window.
    /// It can stop updating then, so new messages may not be readable yet.
    func isHidden() -> Bool {
        guard let app = discord() else { return true }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        var inFront: [CGRect] = []
        for window in windows where window[kCGWindowLayer as String] as? Int == 0 {
            guard let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            if window[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier {
                if !inFront.contains(where: { $0.contains(frame) }) { return false }
            } else {
                inFront.append(frame)
            }
        }
        return true
    }

    /// The channel currently shown in the message list, if it is still on screen.
    private func rows() -> [(node: AXNode, channel: String, id: UInt64)] {
        (list?.children ?? []).compactMap { node in
            // A row can be wrapped in an extra, nameless element.
            for candidate in [node] + (node.domID.isEmpty ? node.children : []) {
                if let row = parseMessageRowID(candidate.domID) { return (candidate, row.channel, row.message) }
            }
            return nil
        }
    }

    func read() -> ChatSnapshot? {
        guard let app = discord() else { return nil }
        var rows = rows()
        if rows.isEmpty || box?.role != "AXTextArea" {
            locate(in: root(app))
            rows = self.rows()
        }
        guard let channel = rows.last?.channel, let box else { return nil }

        let messages = rows.suffix(Self.messagesToRead).compactMap { row -> ChatMessage? in
            if let known = cache[row.id] { return known }
            let message = readMessage(row.node, id: row.id)
            // A row can be read while Discord is still filling it in, which could pin it on
            // the wrong person. Only trust it once it reads the same twice.
            guard unconfirmed[row.id] == message else {
                unconfirmed[row.id] = message
                return nil
            }
            cache[row.id] = message
            unconfirmed[row.id] = nil
            return message
        }
        if cache.count > 500 { cache = cache.filter { id, _ in messages.contains { $0.id == id } } }

        let title = [box.string("AXDescription"), box.string("AXTitle"), box.string("AXPlaceholderValue")]
            .first { !$0.isEmpty } ?? "this chat"
        return ChatSnapshot(channelID: channel, title: title, messages: messages, draft: boxText())
    }

    private func readMessage(_ row: AXNode, id: UInt64) -> ChatMessage {
        var name: String?, heading: String?, text = ""
        row.walk { node, _ in
            // Quoted replies carry another message's number, so they never match here.
            switch node.domID {
            case "message-content-\(id)":
                text = node.text
                return false
            case "message-username-\(id)":
                name = node.firstText
                return false
            default:
                if node.role == "AXHeading", heading == nil { heading = node.firstText }
                return true
            }
        }
        if text.hasSuffix("(edited)") { text = String(text.dropLast(8)).trimmingCharacters(in: .whitespaces) }
        return ChatMessage(id: id, author: name ?? heading, text: text)
    }

    // MARK: Typing

    /// Brings Discord forward, then types and sends each message, pausing in between.
    func send(_ messages: [String], pause: Double, inChannel channel: String) async throws {
        guard let app = discord(), let before = read(), before.channelID == channel, let box else {
            throw ScreenError.movedAway
        }
        guard before.draft.isEmpty else { throw ScreenError.draftInBox }

        let previous = NSWorkspace.shared.frontmostApplication
        defer { if previous?.processIdentifier != app.processIdentifier { bringForward(previous) } }

        bringForward(app)
        try await wait { self.isInFront(app) }
        AXUIElementSetAttributeValue(box.element, "AXFocused" as CFString, kCFBooleanTrue)
        try await wait { self.isFocused(box, in: app) }

        for (index, text) in messages.enumerated() {
            if index > 0 { try await Task.sleep(for: .seconds(pause)) }
            guard rows().last?.channel == channel else { throw ScreenError.movedAway }
            guard boxText().isEmpty else { throw ScreenError.draftInBox }
            try await type(text, into: box, of: app, inChannel: channel)
        }
    }

    /// Types one message, checks it, and presses Return.
    private func type(
        _ text: String, into box: AXNode, of app: NSRunningApplication, inChannel channel: String
    ) async throws {
        // The space at the end closes any emoji or command popup, so Return sends the message.
        for character in text + " " {
            guard isInFront(app) else { throw ScreenError.movedAway }
            press(key: 0, typing: String(character), pid: app.processIdentifier)
            try await Task.sleep(for: .milliseconds(10))
        }
        do { try await wait { comparable(self.boxText()) == comparable(text) } } catch is ScreenError {
            throw ScreenError.typingFailed
        }

        guard isInFront(app), isFocused(box, in: app), rows().last?.channel == channel else {
            throw ScreenError.movedAway
        }

        press(key: 36, typing: nil, pid: app.processIdentifier)
        do { try await wait { self.boxText().isEmpty } } catch is ScreenError { throw ScreenError.notSent }
    }

    private func bringForward(_ app: NSRunningApplication?) {
        guard let app else { return }
        app.activate()
        // macOS can ignore activate() when it comes from a background app; this isn't ignored.
        AXUIElementSetAttributeValue(root(app).element, "AXFrontmost" as CFString, kCFBooleanTrue)
    }

    private func isInFront(_ app: NSRunningApplication) -> Bool {
        AXNode(element: root(app).element).value("AXFrontmost") as? Bool ?? false
    }

    private func isFocused(_ node: AXNode, in app: NSRunningApplication) -> Bool {
        root(app).node("AXFocusedUIElement").map { CFEqual($0.element, node.element) } ?? false
    }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<40 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw ScreenError.movedAway
    }

    /// Key presses go to Discord only, never to whichever app happens to be in front.
    private func press(key: CGKeyCode, typing text: String?, pid: pid_t) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { continue }
            event.flags = []
            if let text {
                let units = Array(text.utf16)
                event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
            }
            event.postToPid(pid)
        }
    }
}

private extension AXNode {
    /// The first piece of text inside, which skips server tags and timestamps after a name.
    var firstText: String? {
        var found: String?
        walk { node, stop in
            guard node.role == "AXStaticText" else { return true }
            let text = node.string("AXValue").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { found = text; stop = true }
            return false
        }
        return found
    }
}
