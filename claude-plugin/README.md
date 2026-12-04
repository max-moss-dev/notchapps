# Chubi for Claude

Ask Claude to build a small app for the Chubi notch on your Mac: a timer, a counter, a set of controls, or a companion
for a Claude Artifact. Claude writes the page and installs it, and it shows up in the Chubi launcher.

## What you need

- A Mac with Chubi installed.
- One of these ways for Claude to reach that Mac:
  - Claude Code running on the Mac itself. The plugin installs apps with `python3`.
  - Claude Desktop with the Chubi extension (Chubi → Settings → Integrations → Claude Desktop). Use it for chats and
    for tasks that run in a sandbox, which cannot write to your Mac on their own.

## Use it

Ask in plain words, for example "make a Chubi app that counts my glasses of water", or run `/chubi:create-app`.

Apps are saved under `~/Library/Application Support/Chubi/ClaudeApps/`.
