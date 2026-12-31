# slopcord

A Mac app that reads the Discord chat on your screen, writes a reply as a character you
invent, types it in and sends it. It uses the AI built into macOS, so it is free, needs no
account or extra downloads, and your chats stay on your computer.

> **Know the risk.** Discord doesn't allow normal accounts to be automated, and can ban
> accounts for it. That applies here too, even though the app only uses the screen and
> keyboard. Use it with friends who are in on it.

## Set up

1. You need macOS 26 or newer on a Mac with an Apple chip, with Apple Intelligence turned on in
   System Settings > Apple Intelligence & Siri.
2. Build the app: run `xcode-select --install` once, then `./scripts/build-app.sh`. It lands in
   `build/Slopcord.app`. (Or download the `Slopcord` file from the latest run in the Actions tab.)
3. Open Slopcord, and allow Accessibility access.
4. Enter your Discord display name and write your character.
5. Open a chat in the Discord app and press **Start in this chat**.

After rebuilding, macOS may ask for Accessibility access again: remove the old Slopcord entry
in System Settings > Privacy & Security > Accessibility, then allow it again.

## Two ways to talk

- **My character:** it plays whoever you describe.
- **The other person:** it copies whoever it is answering. It learns their favourite words,
  phrases, openers, emoji, message length, capitals, punctuation, topics and
  opinions, and how many messages they send in a row. It gets closer the more
  they write. It keeps up to 500 of their messages in
  `~/Library/Application Support/Slopcord/styles.json`, only on your Mac. **Forget** deletes them.

## How it behaves

- It only answers in the chat that was open when you pressed Start, including anything
  you haven't answered yet.
- Keep part of Discord's window visible. Discord may stop updating while it's fully covered.
- Discord comes to the front for a few seconds while it types, then your previous app returns.
- It pauses if you switch chats or have an unsent message, and stops if you click away mid-typing.
- It never types `@`, so it can't ping anyone.
- If someone asks whether it's an AI, it is told to admit it.
- Apple's AI refuses some messages; those are skipped and counted in the window.
- It stops after 30 replies, so it can't get stuck in an endless conversation.

## Code

- `Sources/SlopcordCore`: what to answer, and the prompt. Run `swift test`.
- `Sources/Slopcord`: the window, Apple's AI, reading Discord, and typing.
