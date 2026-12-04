---
name: create-app
description: Create or update a custom macOS notch miniapp in Chubi on the user's request. Use for new Chubi widgets, timers, controls, and companion miniapps for Claude Artifacts.
---

# Create a Chubi miniapp

The app is installed on the Mac that runs Chubi. Install an app when the user requests one. Publishing or editing an Artifact alone does not trigger installation.

## How to reach the Mac

- **The Chubi connector tools are available** (`list_chubi_apps`, `get_chubi_app`, `save_chubi_app`, from Chubi's Claude Desktop extension): use them in steps 2 and 4 instead of the script. They run on the Mac even when your shell is a sandbox.
- **No connector, and your shell runs on the Mac** (`uname` prints `Darwin`): use the script as written below. It needs `python3`.
- **Neither** (a sandbox or a cloud session): you cannot install the app. Ask the user to add the Chubi extension (Chubi → Settings → Integrations → Claude Desktop), or to run Claude Code on that Mac.

## Steps

1. Decide what the notch interface needs to show and what actions it needs to expose. When adapting an Artifact, read the available source and preserve the requested behavior. If the companion needs to share live state with the browser artifact, establish how both sides will communicate. The local bridge below only connects the installed miniapp to Chubi. The legacy artifact timer is documented in [artifact-timer.md](artifact-timer.md).
2. Run `python3 "${CLAUDE_PLUGIN_ROOT}/scripts/miniapp.py" list` to see installed IDs and titles. Use a new descriptive ID such as `claude-focus-session` for a new app. When updating, reuse the installed ID and start from the page at the reported path.
3. Implement a complete UTF-8 HTML document in a local file using inline CSS and JavaScript. Keep it self-contained. Render a transparent page designed for the black notch at about 380 px wide. Support keyboard use and use a vertical list or internal scrolling for longer content. Send the measured content height with `window.chubi.island.resize(height)` (60–480 px). For expanded view, use `island.view()` and `island.on('view', ...)` to adapt the layout.
4. Test the controls, state changes, and resize behavior. Install using the command below. Add `--update` only if the user requests changes to the existing app. Each app keeps its storage by ID through updates.

```sh
python3 "${CLAUDE_PLUGIN_ROOT}/scripts/miniapp.py" install --id "$app_id" --name "$app_name" --html "$html_path"
```

Check the returned ID with `list`. The app appears in the Chubi launcher with a compatible local build. Report the app name, what it does, and whether you verified it in the live launcher.

## Live sync and flights with an Artifact

For an Artifact that flies a card into the notch or shares state with a miniapp, call the connector tool `get_chubi_artifact_kit` (Chubi's Claude Desktop extension, listed as Chubi) and follow it. It covers both sides. Add flights only for the actions the user names.

## Local bridge

- **A timer, countdown or anything else in progress must be published with island.update so the closed notch shows it: title, endsAt (Unix ms) and duration (seconds) draw a ring with the time left, playing:false marks a pause; call island.end() when nothing runs. A page that only draws its own timer shows nothing in the closed notch.**
- `window.chubi.island.update({ title, subtitle, icon, tint, endsAt, actions })` publishes status from this app. Set `endsAt` to Unix milliseconds for a countdown, or use `startedAt` for elapsed time. Actions take `{ id, title, icon }`. Handle actions with `island.on('action', ({ id }) => …)`. Clear status with `island.end()`.
- Use `chubi.island.on('open', …)` or render from saved state when the page opens. For a running timer, persist the deadline and compute remaining time from `Date.now()`.
- Use `localStorage` for app-local state. Each app ID gets a separate data store.
- `chubi.app.open()` opens the miniapp itself. Keep native calls within this documented bridge.
