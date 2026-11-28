# The Claude notch (2026-11-28)

NotchApps is a notch app for Claude first; everything else is secondary. The look, the waves, the Claude session hooks,
the file shelf and its landing pad come from Orc (`../orc`).

## The island

- **With a camera notch** the island grows out of it. **Without one** it is a floating pill inside the menu bar, a little
  below the top edge, rounded on every side (`Services/IslandGeometry.swift`).
- **Idle, no notch:** a small hero whose eyes follow the pointer (`Views/IslandMascot.swift`). It blinks, dozes after 90 s
  without pointer movement and grows to say hello on hover.
- **Closed with activity:** mark, short title (floating only) and value. A Claude session comes before anything else.
- **Open:** a header (back, running apps, apps, close on an app page, pin, settings), then the page. Without a notch the
  running apps sit in the middle of the header, under a camera notch on its left.
- **Running apps:** an app runs once it is opened from the launcher, or when something outside starts it (a Claude
  session, media, a timer or any live status). A sideways swipe moves only between the running apps and the Activity
  page (listed while something is going on); from the launcher it enters the first or the last of them, a swipe down
  opens the launcher. The round close button ends the app on screen: its activities are dismissed and it leaves the
  swipe. The launcher marks the running apps and dims the others.
- **Size of a page:** each app opens at the least room it needs. Native pages report their content height within limits
  per app (`IslandGeometry.nativeHeight`); web pages are measured by the host unless they call `notch.island.resize`.
- **Resizing** (`Views/IslandResizeHandles.swift`): drag an edge, a bottom corner or any empty spot, inside web pages
  too. Dragging down also widens. The island pins itself as the drag starts and never gets smaller than normal. A
  magnet holds the normal size for the first 48 pt and pulls until 140 pt (orange rim, trackpad tap); letting go below
  96 pt returns to normal. At most 820 × 640 and 62 % of the screen height. A double click on an empty spot or an edge,
  unpinning, closing or changing the page returns to normal.
- **Closed with a timer:** a live status with `endsAt` shows a ring and the remaining time while it runs; with
  `duration` the ring also fills.
- **Waves** (`Services/IslandAlarmCue.swift`): a wave across the screen when Claude asks or finishes and when other
  things start or end; a light under the menu bar while something runs. Claude's ordinary work stays quiet, as in Orc.

## Bundled apps

| App | What it shows | Code |
| --- | --- | --- |
| Claude | Live and recent sessions; tokens, estimated API cost, plan limits, by day, model and project | `Services/ClaudeUsage.swift`, `Views/IslandClaudeApp.swift` |
| Media | The system's now playing (private MediaRemote, answers up to macOS 15.3): cover, position, controls | `Services/NowPlayingService.swift`, `Views/IslandMediaApp.swift` |
| Files | The shelf: carry files, folders or links to the notch, drag them out again | `Services/ShelfStore.swift`, `Services/IslandHelipad.swift`, `Views/IslandFilesShelf.swift` |
| Memory & CPU | Unchanged web page | `Apps/running-apps` |

The first three are drawn natively (`Models/NativeApps.swift`); their folders in `Apps/` only list them.

Removed from the bundle: Artifacts, Tasks, Pomodoro, Time (they are in git history). The day and meeting trackers are no
longer started. Integrations are off until switched on, except the Claude artifact timer.

## Claude Code sessions

The **Claude** switch (settings in the notch, or "Connect" on the Claude page) adds this app's hooks to
`~/.claude/settings.json`; a copy of the old file is saved as `settings.json.notchapps-backup`. Hooks of other apps (Orc,
Notchy) stay. Then the notch shows each session's work, permission requests with Allow / Deny (45 s, after that Claude
asks as usual), questions with up to three choices, "needs you", and the finished reply with a field to answer.

## Settings

The gear opens switches inside the notch: Claude, Waves, Sounds, Hero, Media, File shelf, Volume HUD, Alerts, Hover open,
At login, Hotkey. "More…" opens the detailed window. While settings are open the island is pinned; leaving them removes
that pin.

## Apps made by Claude

A red cross on the tile in the launcher (on hover), or "Delete app…" in the app's menu, asks once and moves the app and
its data to the Trash. Bundled apps cannot be deleted.

The notch knows about a page's timer only when the page publishes it with `notch.island.update({title, endsAt,
duration, actions})` and ends it with `notch.island.end()`. The extension's instructions (1.4.0), the artifact kit and
the plugin skill require this; no separate system integration is needed. Example:
`claude-desktop/examples/xpomodoro/miniapp.html`.

## Data

`~/Library/Application Support/NotchApps/Files/` holds the shelf (copies; removing one moves it to the Trash).
Claude transcripts under `~/.claude/projects` are read only.

## Build and test

Commands: `docs/claude-artifacts.md` (Swift 6.0.3 toolchain, SDK MacOSX14.2).
