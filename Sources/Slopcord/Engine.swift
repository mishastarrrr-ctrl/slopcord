import AppKit
import ApplicationServices
import SlopcordCore

@MainActor
final class Engine: ObservableObject {
    /// Stops a runaway conversation, for example with another bot.
    static let maxReplies = 30

    enum ModelState: Equatable { case checking, noOllama, missing, downloading(Double), ready }

    @Published private(set) var running = false
    @Published private(set) var status = "Off"
    @Published private(set) var chat: ChatSnapshot?
    @Published private(set) var log: [String] = []
    @Published private(set) var trusted = AXIsProcessTrusted()
    @Published private(set) var modelState = ModelState.checking

    private let screen = DiscordScreen()
    private let ollama = Ollama()
    private var task: Task<Void, Never>?

    // MARK: Setup

    func requestAccess() {
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    /// Called every couple of seconds by the window to keep the setup steps and preview current.
    func refresh(model: String) async {
        trusted = AXIsProcessTrusted()
        if !running, trusted { chat = await screen.read() }
        if case .downloading = modelState { return }
        do {
            modelState = try await ollama.installedModels().contains(model) ? .ready : .missing
        } catch {
            modelState = .noOllama
        }
    }

    func download(model: String) async {
        modelState = .downloading(0)
        do {
            let (bytes, _) = try await URLSession.shared.bytes(for: ollama.pullRequest(model: model))
            for try await line in bytes.lines {
                if let progress = try Ollama.pullProgress(line: line) { modelState = .downloading(progress) }
            }
        } catch {
            status = "Download failed: \(error.localizedDescription)"
        }
        modelState = .checking
        await refresh(model: model)
    }

    // MARK: Running

    func start(myName: String, character: String, model: String) {
        guard !running, let chat else { return }
        running = true
        log = []
        status = "Watching \(chat.title)"
        task = Task {
            do {
                try await run(chat, myName: myName, character: character, model: model)
            } catch is CancellationError {
                status = "Off"
            } catch {
                status = "Stopped: \(error.localizedDescription)"
            }
            running = false
            try? await ollama.unload(model: model)
        }
    }

    func stop() { task?.cancel() }

    private func run(_ first: ChatSnapshot, myName: String, character: String, model: String) async throws {
        var tracker = ReplyTracker(myName: myName, startingFrom: first)
        var lastSeen: UInt64?
        var replies = 0

        while true {
            try await Task.sleep(for: .seconds(2))
            guard let now = await screen.read() else {
                status = "Paused: can't see a Discord chat"
                continue
            }
            chat = now
            guard now.channelID == first.channelID else {
                status = "Paused: go back to \(first.title) to continue"
                continue
            }
            guard let newest = tracker.pending(in: now.messages).last else {
                status = "Watching \(first.title)"
                continue
            }
            guard now.draft.isEmpty else {
                status = "Paused: you have an unsent message in Discord"
                continue
            }
            // Wait until they've stopped sending, so several quick messages get one answer.
            guard newest.id == lastSeen else {
                lastSeen = newest.id
                continue
            }

            status = "Thinking…"
            let history = tracker.resolve(now.messages)
            let prompt = Prompt.build(character: character, history: history, isMine: tracker.isMine)
            let reply = try await ollama.reply(model: model, messages: prompt)
            try Task.checkCancellation()

            // You may have answered it yourself in the meantime.
            guard let latest = await screen.read(), latest.channelID == first.channelID,
                  !tracker.pending(in: latest.messages).isEmpty else { continue }
            tracker.markHandled(upTo: newest.id)
            guard !reply.isEmpty else { continue }

            status = "Typing…"
            tracker.willSend(reply)
            try await screen.send(reply, inChannel: first.channelID)
            log.append(reply)
            replies += 1
            if replies >= Self.maxReplies {
                status = "Stopped after \(replies) replies. Press Start to keep going."
                return
            }
            try await Task.sleep(for: .seconds(4))
        }
    }
}
