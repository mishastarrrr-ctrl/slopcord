# slopcord

A Mac app that reads the Discord chat on your screen, writes a reply as a character you
invent, types it in and sends it. The AI runs on your Mac with [Ollama](https://ollama.com),
so it is free and your chats stay on your computer.

> **Know the risk.** Discord doesn't allow normal accounts to be automated, and can ban
> accounts for it. That applies here too, even though the app only uses the screen and
> keyboard. Use it with friends who are in on it.

## Set up

1. Install and open [Ollama](https://ollama.com/download).
2. Build the app: run `xcode-select --install` once, then `./scripts/build-app.sh`. It lands in
   `build/Slopcord.app`. (Or download the `Slopcord` file from the latest run in the Actions tab.)
3. Open Slopcord, allow Accessibility access, and download the model.
4. Enter your Discord display name and write your character.
5. Open a chat in the Discord app and press **Start in this chat**.

After rebuilding, macOS may ask for Accessibility access again: remove the old Slopcord entry
in System Settings > Privacy & Security > Accessibility, then allow it again.

## How it behaves

- It only answers in the chat that was open when you pressed Start, and only messages that
  arrive after that.
- Discord comes to the front for a few seconds while it types, then your previous app returns.
- It pauses if you switch chats or have an unsent message, and stops if you click away mid-typing.
- It never types `@`, so it can't ping anyone.
- If someone asks whether it's an AI, it is told to admit it.
- It stops after 30 replies, so it can't get stuck in an endless conversation.

## Models

| Model | Download | Memory while running | Quality |
|---|---|---|---|
| Gemma 1B (default) | 815 MB | about 1.3 GB | Holds a character well, short replies |
| Gemma 270M | 292 MB | about 0.6 GB | Often makes no sense |

Memory was measured on Linux and may differ a little on a Mac. It is freed when you press Stop.

## Code

- `Sources/SlopcordCore`: what to answer, the prompt, and talking to Ollama. Run `swift test`.
- `Sources/Slopcord`: the window, reading Discord, and typing.
