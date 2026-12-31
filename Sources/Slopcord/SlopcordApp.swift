import AppKit
import SlopcordCore
import SwiftUI

@main
struct SlopcordApp: App {
    @StateObject private var engine = Engine()

    var body: some Scene {
        Window("Slopcord", id: "main") {
            ContentView(engine: engine).frame(minWidth: 440, minHeight: 620)
        }
        .windowResizability(.contentMinSize)
    }
}

struct ContentView: View {
    @ObservedObject var engine: Engine
    @AppStorage("myName") private var myName = ""
    @AppStorage("character") private var character = ""
    @AppStorage("copyThem") private var copyThem = false

    @ViewBuilder private func learned(_ label: String, _ items: [String]) -> some View {
        if !items.isEmpty { LabeledContent(label, value: items.joined(separator: ", ")) }
    }

    private func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The first thing still missing, or nil when everything is ready.
    private var todo: String? {
        if !engine.trusted { return "Allow Accessibility access first" }
        if engine.aiProblem != nil { return "Set up the AI first" }
        if isBlank(myName) { return "Enter your Discord name" }
        if !copyThem, isBlank(character) { return "Write a character" }
        if engine.chat == nil { return "Open a chat in Discord" }
        return nil
    }

    var body: some View {
        Form {
            Section {
                HStack {
                    VStack(alignment: .leading) {
                        Text(engine.running ? "On" : "Off").font(.title2.bold())
                        if engine.status != "Off" { Text(engine.status).foregroundStyle(.secondary) }
                        if !engine.running, let todo { Text("Next: \(todo)").foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if engine.running {
                        Button("Stop") { engine.stop() }.controlSize(.large).tint(.red)
                    } else {
                        Button("Start in this chat") {
                            engine.start(myName: myName, character: character, copyThem: copyThem)
                        }
                        .controlSize(.large)
                        .disabled(todo != nil)
                    }
                }
                .buttonStyle(.borderedProminent)
            }

            if !engine.trusted {
                Section("Permission") {
                    Text("Slopcord needs Accessibility access to read Discord's window and type in it.")
                    Button("Allow access…") { engine.requestAccess() }
                }
            }

            Section("AI") {
                if let problem = engine.aiProblem {
                    Text(problem)
                } else {
                    Label("Built into your Mac and ready", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            Section("You") {
                TextField("Your display name in Discord", text: $myName)
                Picker("Talk like", selection: $copyThem) {
                    Text("My character").tag(false)
                    Text("The other person").tag(true)
                }
                .pickerStyle(.segmented)
                if copyThem {
                    Text("Learns how they text from their messages in this chat. Everything stays on this Mac.")
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading) {
                        Text("Character: who should the AI be, and how do they talk?")
                        TextEditor(text: $character).font(.body).frame(minHeight: 90)
                    }
                }
            }
            .disabled(engine.running)

            if copyThem, let style = engine.style {
                Section("Learned from \(style.name): \(style.messageCount) messages") {
                    ForEach(style.habits, id: \.self) { Text($0) }
                    learned("Words", style.words)
                    learned("Phrases", style.phrases)
                    learned("Starts with", style.openers)
                    learned("Emoji", style.emoji)
                    learned("Topics", style.topics)
                    if !style.opinions.isEmpty {
                        LabeledContent("Opinions", value: style.opinions.joined(separator: "\n"))
                    }
                    Button("Forget \(style.name)") { engine.forget(style.name) }.disabled(engine.running)
                }
            }

            Section("What Slopcord sees") {
                if let chat = engine.chat {
                    Text(chat.title).bold()
                    ForEach(chat.messages.suffix(4)) { message in
                        let isYou = message.author.map(ReplyTracker.key) == ReplyTracker.key(myName)
                        Text("\(message.author ?? "(same person)")\(isYou ? " (you)" : ""): \(message.text)")
                            .lineLimit(2)
                    }
                } else {
                    Text("No open Discord chat found.").foregroundStyle(.secondary)
                }
            }

            if engine.skipped > 0 {
                Text("Apple's AI declined to answer \(engine.skipped) message(s), so they were skipped.")
                    .foregroundStyle(.secondary)
            }

            if !engine.log.isEmpty {
                Section("Sent") {
                    ForEach(Array(engine.log.enumerated().reversed()), id: \.offset) { Text($0.element) }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            while !Task.isCancelled {
                await engine.refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
