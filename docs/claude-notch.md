# The Claude notch (2026-11-28)

Chubi is a notch app for Claude first; everything else is secondary. The look, the waves, the Claude session hooks,
the file shelf and its landing pad come from Orc (`../orc`).

## Name

The app is **Chubi** (Чубі). The icon is a round blob with a forelock: `Assets/Chubi.svg` (`Chubi-small.svg` at 16 and
32 px), rendered by `script/generate_app_icon.sh`; the menu bar glyph is `Views/ChubiGlyph.swift`.

| What | Value |
| --- | --- |
| Bundle ID | `app.chubi.mac` (ad-hoc signature requirement pinned to it) |
| Data and logs | `~/Library/Application Support/Chubi/`, `~/Library/Logs/Chubi/` |
| Recordings and screenshots | Movies → Chubi, Pictures → Chubi |
| Links | `chubi://…`; the auth server `auth.chubi.invalid` is a placeholder until there is a domain |
| Claude Desktop connector | `chubi`, shown as Chubi; Artifacts call `host:Chubi` |
| Claude Code plugin | `chubi` (`/chubi:create-app`) |
| Browser extension | native host `app.chubi.media`, `ChubiMediaHost`, `__chubi*` messages |
| Mini app bridge | `window.chubi` |
| Swift code | module `Orc` (the code it started from), `CHUBI_*` variables |

In code and docs, "notch" means the screen's camera notch and the island around it.

`App/IdentityMigration.swift` moves the data, settings and hooks of the earlier identity once, at the first launch.

## The island

- **With a camera notch** the island grows out of it. **Without one** it is a floating pill inside the menu bar, a little
  below the top edge, rounded on every side (`Services/IslandGeometry.swift`).
- **Idle, no notch:** a small hero whose eyes follow the pointer (`Views/IslandMascot.swift`). It blinks, dozes after 90 s
  without pointer movement and grows to say hello on hover.
- **Closed with activity:** mark, short title (floating only) and value. What waits for the user comes first; else the
  process of the app the island was closed on; if that app runs nothing, the process that started first. No app,
  Claude included, goes ahead of the others.
- **While the screen is recorded:** the closed island shows the recording (a question or an alarm still goes first) and a
  round red Stop at its right end; pressing it stops without opening the island. Whatever else holds the row, and during
  an announcement, the Stop stays. A recording announces nothing and sends no wave.
- **Brightness bar:** only for a deliberate change (a key, a slider). Automatic brightness creeps in small steps and
  stays out of the notch (`SystemHUD.brightnessStep`).
- **Open:** a header, then the page. Left: back and the page's name. Middle (under a camera notch, left, where the island is 620 wide and only as many pages as fit before the camera show): the switcher,
  all apps first, then the running ones. Right: quiet one-colour buttons, pin, settings and, on an app page, a close
  button that is always the outermost and a little larger. The pin leans while off and stands upright when on; nothing
  in the header glows.
- **Closing:** opened by a click (the default), the island stays when the pointer leaves and closes on a click outside;
  opened by hovering (the Hover open switch), it closes as the pointer leaves. A pin keeps it through clicks outside too.
  On the settings it always waits for a click outside, pinned or not, and shows no pin button.
- **Double click** on an empty spot or an edge of the open island: on an island dragged larger it brings back the normal
  open size and takes the pin off; otherwise it pins the island or lets it go (not on the settings). The island stays
  open either way.
- **Right click** opens a menu only on a launcher tile (Hide, and Delete for apps made by Claude); the rest of the
  notch has none. A swipe sideways or up closes the settings in the notch.
- **Running apps:** an app runs once it is opened from the launcher, or when something outside starts it (a Claude
  session, media, a timer or any live status). A sideways swipe follows the header: the apps list, the Activity page
  (listed while something is going on), then the running apps. Going left from the first of them opens the apps list;
  going right from the list enters the first. A swipe down anywhere on the island opens the list too, unless the content
  under the pointer can scroll that way (a swipe that starts in the header always counts); swiping down (or up) on the
  list returns to the page it was opened from. A mouse wheel does the same, with the first notch of a turn. The round
  close button ends the app on screen: its activities are dismissed and it leaves the swipe. The launcher marks the
  running apps and dims the others.
- **Size of a page:** each app opens at the least room it needs. Native pages report their content height within limits
  per app (`IslandGeometry.nativeHeight`); web pages are measured by the host unless they call `chubi.island.resize`.
- **Resizing** (`Views/IslandResizeHandles.swift`): drag an edge, a bottom corner or any empty spot, inside web pages
  too. Dragging down also widens. Dragging does not pin; an island released with the pointer just off it waits for the
  pointer to come back or a click outside. It never gets smaller than normal. A magnet holds the normal size for the
  first 48 pt and pulls until 140 pt (orange rim, trackpad tap); letting go below 96 pt returns to normal. At most
  820 × 640 and 62 % of the screen height. A double click, closing or changing the page returns to normal.
- **Closed with a timer:** a live status with `endsAt` shows a ring and the remaining time while it runs; with
  `duration` the ring also fills.
- **Waves** (`Services/IslandAlarmCue.swift`): one broad, soft wave with sparks spreads from the notch across the
  screen when Claude asks or finishes and when other things start or end; a light under the menu bar while something
  runs. Claude's ordinary work stays quiet, as in Orc.
- **Flights** (`Services/ClaudeArtifactFlight.swift`): a card asked for by a Claude artifact flies from the pointer into
  the notch. What the miniapp publishes for the same press waits until the card lands; with nothing published the card
  stays as a notice (8 s, or until its `endsAt`).

## Bundled apps

| App | What it shows | Code |
| --- | --- | --- |
| Claude | Live and recent sessions with a panel for each; tokens, estimated API cost, plan limits, by day, model and project | `Services/ClaudeUsage.swift`, `Services/ClaudeSessionDetail.swift`, `Views/IslandClaudeApp.swift`, `Views/IslandTaskPanel.swift` |
| Player | The system's now playing (private MediaRemote, answers up to macOS 15.3): cover, position, controls; the latest screen recordings | `Services/NowPlayingService.swift`, `Views/IslandMediaApp.swift` |
| Media | The shelf: screenshots, screen recordings, and files, folders or links carried to the notch; pictures open large, drag anything out again | `Services/ShelfStore.swift`, `Services/IslandHelipad.swift`, `Views/IslandFilesShelf.swift` |
| Tasks | A short list; one task runs at a time and the closed notch counts its whole time, with Pause and Done | `Apps/TasksApp.swift` |
| Calendar | A month and a day's events from the macOS calendars; a countdown 10 minutes before a meeting, Join when it has a video link | `Apps/CalendarApp.swift` |
| Clipboard | The last 60 copied texts, links, pictures and files; click to copy again, pause, clear. Pictures are files of the shared storage, so Media lists them too | `Apps/ClipboardApp.swift` |
| Recorder | Records the screen, a window or an area, microphone optional, and shows its recordings (also in Media); while it runs the closed notch shows its time and a Stop | `Apps/RecorderApp.swift`, `Services/CaptureStore.swift` |
| Screenshot | Captures an area to the clipboard and shows its screenshots (also in Media) | `Apps/ScreenshotApp.swift`, `Views/IslandKeptFiles.swift` |
| Mirror | The camera, only while the page is on screen | `Apps/MirrorApp.swift` |
| Memory & CPU | Unchanged web page | `Apps/running-apps` |

All but the last are drawn natively (`Models/NativeApps.swift`, sources under `Sources/Orc/`); their folders in `Apps/`
only list them.

**One storage, one preview:** every picture and video the apps keep is a single file in `ShelfStore` (the app with id
`files`, shown as Media). Clipboard, Screenshot, Recorder and Player list those same files; thumbnails, tiles and
actions are in `Views/IslandKeptFiles.swift`, the preview of a picture or video in `Views/IslandPreview.swift`.
Deleting a file anywhere moves it to the Trash and removes it from every list. What the clipboard forgets on its own
(Clear, the 60 limit) is deleted for good if the clipboard brought it. Text, links and file lists stay in the
clipboard history only.

**Hiding:** "Hide" in the right-click menu of an app's tile takes it off the launcher; the
"Hidden" tile lists them with a plus to bring each back. A hidden app still runs when something happens in it.

**Permissions** are asked only from a button: calendars, camera, microphone, screen recording. With ad-hoc signing
(local builds) macOS may ask again after a rebuild.

Removed from the bundle: Artifacts and the web versions of Tasks, Pomodoro and Time (in git history). The day and
meeting trackers are no longer started. Integrations are off until switched on, except the Claude artifact timer.

## Claude Code sessions

The **Claude** switch (settings in the notch, or "Connect" on the Claude page) adds this app's hooks to
`~/.claude/settings.json`; a copy of the old file is saved as `settings.json.chubi-backup`. Hooks of other apps (Orc,
Notchy) stay. Then the notch shows each session's work, permission requests with Allow / Deny (45 s, after that Claude
asks as usual), questions with up to three choices, "needs you", and the finished reply with a field to answer.

**The panel of a session** (`Views/IslandTaskPanel.swift`): every session's row (running, waiting, asking, finished,
and on the Claude page the recent ones) has the same chevron, and a click anywhere on it opens the same panel in place.
Nothing else leaves the notch: only **Open in Claude** in the panel opens the session, in Claude Desktop when it knows
it, else resumed in a terminal window. The panel is as tall as its text, up to 310 pt of scrolling. It shows the title,
state and time, folder, branch, where and when it started and the model; a finished one the request, the reply and the
field to answer; a running one the current step, what Claude last said, the request and the last steps. All of it but
the state comes from the start and end of the session's transcript (`Services/ClaudeSessionDetail.swift`), read again
every 3 s while the panel is open; a Codex session shows only what its hooks send. A panel open on a running session
stays open on its result. A click on a session's banner or preview line opens the island with its panel open.

The recent sessions on the Claude page are folded under **Recent** until it is clicked.

## Settings

The gear opens switches inside the notch: Claude, Waves, Sounds, Hero, Media, File shelf, Volume HUD, Alerts, Hover open,
At login, Hotkey. "More…" opens the detailed window.

## Apps made by Claude

"Delete" in the right-click menu of its launcher tile removes the tile at once, without another question, and moves
the app and its data to the Trash in the background; if that fails the tile comes back with the reason under the tiles.
Bundled apps cannot be deleted; every tile's menu can hide it.

The notch knows about a page's timer only when the page publishes it with `chubi.island.update({title, endsAt,
duration, actions})` and ends it with `chubi.island.end()`. The extension's instructions (1.4.0), the artifact kit and
the plugin skill require this; no separate system integration is needed. Example:
`claude-desktop/examples/xpomodoro/miniapp.html`.

## Data

`~/Library/Application Support/Chubi/Files/` holds the shelf (copies; removing one moves it to the Trash).
`NativeApps/` there holds tasks and the clipboard history, readable by the user only (a `notes.json` left by the removed
Notes app stays as it was); copies that apps mark as
secret or passing (password managers) are never kept.
Claude transcripts under `~/.claude/projects` are read only.

## Build and test

Commands: `docs/claude-artifacts.md` (Swift 6.0.3 toolchain, SDK MacOSX14.2).
