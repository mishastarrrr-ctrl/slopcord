import AppKit
import ApplicationServices
import SlopcordCore

@MainActor
final class Engine: ObservableObject {
    /// Stops a runaway conversation, for example with another bot.
    static let maxReplies = 30

    @Published private(set) var running = false
    @Published private(set) var status = "Off"
    @Published private(set) var chat: ChatSnapshot?
    @Published private(set) var log: [String] = []
    /// Messages Apple's AI declined to answer.
    @Published private(set) var skipped = 0
    /// What has been learned about whoever wrote last, when copying them.
    @Published private(set) var style: Style?
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var aiProblem = AppleAI.problem

    private let screen = DiscordScreen()
    private var memory = StyleMemory()
    private let memoryFile = URL.applicationSupportDirectory.appending(path: "Slopcord/styles.json")
    private var task: Task<Void, Never>?

    init() {
        if let data = try? Data(contentsOf: memoryFile),
           let saved = try? JSONDecoder().decode(StyleMemory.self, from: data) { memory = saved }
    }

    // MARK: Learning

    private func saveMemory() {
        do {
            try FileManager.default.createDirectory(
                at: memoryFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(memory).write(to: memoryFile, options: .atomic)
        } catch {
            log.append("Couldn't save what was learned: \(error.localizedDescription)")
        }
    }

    private func learn(from messages: [ChatMessage]) {
        let changed = memory.learn(from: messages)
        if changed { saveMemory() }
        if let name = messages.last(where: { $0.author != nil })?.author, changed || style?.name != name {
            style = memory.style(of: name)
        }
    }

    func forget(_ name: String) {
        memory.forget(name)
        saveMemory()
        style = nil
    }

    // MARK: Setup

    func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Called every couple of seconds by the window to keep the setup steps and preview current.
    func refresh() async {
        trusted = AXIsProcessTrusted()
        aiProblem = AppleAI.problem
        if !running, trusted { chat = await screen.read() }
    }

    // MARK: Running

    func start(myName: String, character: String, copyThem: Bool) {
        guard !running, let chat else { return }
        running = true
        log = []
        skipped = 0
        style = nil
        status = "Watching \(chat.title)"
        task = Task {
            // Without this, macOS slows the app down whenever its window is in the background.
            let activity = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep, reason: "Watching Discord")
            defer { ProcessInfo.processInfo.endActivity(activity) }
            AppleAI.warmUp()
            do {
                try await run(chat, myName: myName, character: character, copyThem: copyThem)
            } catch is CancellationError {
                status = "Off"
            } catch {
                status = "Stopped: \(error.localizedDescription)"
            }
            running = false
        }
    }

    func stop() { task?.cancel() }

    private func run(_ first: ChatSnapshot, myName: String, character: String, copyThem: Bool) async throws {
        var tracker = ReplyTracker(myName: myName)
        var lastSeen: UInt64?
        var quietSince = ContinuousClock.now
        var replies = 0

        while true {
            try await Task.sleep(for: .milliseconds(500))
            guard let now = await screen.read() else {
                status = "Paused: can't see a Discord chat"
                continue
            }
            chat = now
            guard now.channelID == first.channelID else {
                status = "Paused: go back to \(first.title) to continue"
                continue
            }
            let pending = tracker.pending(in: now.messages)
            if copyThem { learn(from: tracker.resolve(now.messages).filter { !tracker.isMine($0) }) }
            guard let newest = pending.last else {
                status = await screen.isHidden()
                    ? "Discord is hidden or covered. Keep part of its window visible or replies may be late."
                    : "Watching \(first.title)"
                continue
            }
            guard now.draft.isEmpty else {
                status = "Paused: you have an unsent message in Discord"
                continue
            }
            // Wait until they've stopped sending, so several quick messages get one answer.
            if newest.id != lastSeen {
                lastSeen = newest.id
                quietSince = .now
            }
            guard quietSince.duration(to: .now) >= .seconds(1) else { continue }

            status = "Thinking…"
            // Unanswered messages go last, even if one of our replies landed below them.
            let history = tracker.resolve(now.messages).filter { !pending.contains($0) } + pending
            let started = ContinuousClock.now
            let copied = copyThem ? newest.author.map(memory.style) : nil
            let count = copied?.messagesToSend() ?? 1
            let prompt = copied.map { Prompt.build(copying: $0, messages: count, history: history, isMine: tracker.isMine) }
                ?? Prompt.build(character: character, history: history, isMine: tracker.isMine)
            var reply = try await AppleAI.reply(to: prompt)
            if let copied {
                // Copying someone tempts the AI to just send their message back, so give it more tries.
                for _ in 0..<2 {
                    guard let text = reply, Style.isParroting(text, of: newest.text) else { break }
                    reply = try await AppleAI.reply(to: prompt)
                }
            }
            var messages = reply.map { Prompt.messages($0, count: count) } ?? []
            if let copied { messages = messages.map(copied.apply).filter { !$0.isEmpty } }
            let seconds = started.duration(to: .now) / .seconds(1)
            try Task.checkCancellation()

            // You may have answered it yourself in the meantime.
            guard let latest = await screen.read(), latest.channelID == first.channelID,
                  !tracker.pending(in: latest.messages).isEmpty else { continue }
            tracker.markHandled(upTo: newest.id)
            guard !messages.isEmpty else {
                skipped += 1
                continue
            }

            status = "Typing…"
            messages.forEach { tracker.willSend($0) }
            try await screen.send(messages, pause: copied?.burstPause ?? 0, inChannel: first.channelID)
            log.append("\(messages.joined(separator: "\n"))  (AI took \(String(format: "%.1f", seconds))s)")
            replies += 1
            if replies >= Self.maxReplies {
                status = "Stopped after \(replies) replies. Press Start to keep going."
                return
            }
        }
    }
}
