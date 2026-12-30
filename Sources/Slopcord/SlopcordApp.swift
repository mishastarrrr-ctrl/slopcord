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
    @AppStorage("model") private var model = AIModel.all[0].id

    private func isBlank(_ text: String) -> Bool { text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// The first thing still missing, or nil when everything is ready.
    private var todo: String? {
        if !engine.trusted { return "Allow Accessibility access first" }
        if engine.modelState != .ready { return "Set up the AI first" }
        if isBlank(myName) { return "Enter your Discord name" }
        if isBlank(character) { return "Write a character" }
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
                            engine.start(myName: myName, character: character, model: model)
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
                Picker("Model", selection: $model) {
                    ForEach(AIModel.all) { Text($0.label).tag($0.id) }
                }
                switch engine.modelState {
                case .checking: Text("Checking…").foregroundStyle(.secondary)
                case .noOllama:
                    Text("Ollama isn't running. It's the free app that runs the AI on your Mac.")
                    Link("Download Ollama", destination: URL(string: "https://ollama.com/download")!)
                case .missing: Button("Download this model") { Task { await engine.download(model: model) } }
                case .downloading(let progress): ProgressView("Downloading…", value: progress)
                case .ready: Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            .disabled(engine.running)

            Section("You") {
                TextField("Your display name in Discord", text: $myName)
                VStack(alignment: .leading) {
                    Text("Character: who should the AI be, and how do they talk?")
                    TextEditor(text: $character).font(.body).frame(minHeight: 90)
                }
            }
            .disabled(engine.running)

            Section("What Slopcord sees") {
                if let chat = engine.chat {
                    Text(chat.title).bold()
                    ForEach(chat.messages.suffix(4)) { message in
                        Text("\(message.author ?? "(same person)"): \(message.text)").lineLimit(2)
                    }
                } else {
                    Text("No open Discord chat found.").foregroundStyle(.secondary)
                }
            }

            if !engine.log.isEmpty {
                Section("Sent") {
                    ForEach(Array(engine.log.enumerated().reversed()), id: \.offset) { Text($0.element) }
                }
            }
        }
        .formStyle(.grouped)
        .task(id: model) {
            while !Task.isCancelled {
                await engine.refresh(model: model)
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }
}
