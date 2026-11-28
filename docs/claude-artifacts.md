# Claude Artifacts and the notch

An Artifact opened in Claude Desktop, in its panel or as the app installed from it, can do two things:

1. **Fly a card into the notch** on a press. The notch shows the news as the card lands: the status the paired
   miniapp publishes for that press, else the card itself as a short notice (a countdown stays until `endsAt`). It
   needs no miniapp.
2. **Share live state with a NotchApps miniapp**, so Start or Pause pressed on either side shows on the other.

Built and fixed on 2026-11-27 (extension 1.3.0). Since 2026-11-28 (1.4.1) the notch shows a flight's news as its card
lands.

## How it works

```mermaid
flowchart LR
    subgraph Claude Desktop
        A[Artifact panel] -->|notchKit| H[host:NotchApps connector]
        B[Installed Artifact app] -->|notchKit| H
        A <-.->|BroadcastChannel| B
    end
    H -->|MCP, stdio| E[Extension<br/>claude-desktop/server]
    E -->|island.sock, one JSON line| I[IslandIngress]
    I --> G[ClaudeNotchBridge]
    M[Miniapp page in the island] -->|window.notch.artifactSync| D[RuntimeBridgeDispatcher]
    D --> G
    G --> S[(Data/ID/artifact-sync.json)]
    G -->|artifactSync event| M
    G -->|only when asked| F[ClaudeArtifactFlight → IslandFlight.land]
```

| File | Part |
| --- | --- |
| `claude-desktop/server/index.js` | The MCP tools Claude and Artifacts call |
| `claude-desktop/server/notch.js` | Socket client; holds a long read until the state changes |
| `claude-desktop/server/kit.js` | `notchKit`, the browser code Artifacts paste, and its guide |
| `Sources/Orc/Services/ClaudeNotchBridge.swift` | Shared state and flights for the extension and miniapp pages |
| `Sources/Orc/Services/ClaudeMiniApps.swift` | The stored snapshot, its revision and which write wins |
| `Sources/Orc/Services/ClaudeArtifactFlight.swift` | Where a flight starts, what the card shows, and what waits for it to land |
| `Sources/Orc/Services/IslandFlight.swift` | `land`: the animation, ending where the held status shows |
| `claude-desktop/examples/xpomodoro/` | A complete Artifact and miniapp pair |

## The contract

### Tools

| Tool | Input | Result |
| --- | --- | --- |
| `fly_to_notch` | flight fields | `{played}` |
| `read_notch_app_sync` | `id`, optional `since`, `wait` (0–25 s) | `{state, revision}` |
| `write_notch_app_sync` | `id`, `state`, optional `expectedRevision`, `flight` | `{state, revision, applied, conflict?, played?}` |
| `get_notch_artifact_kit` | none | the kit and rules as text |

Flight fields: `title`, `subtitle`, `icon` (SF Symbol), `tint` (`#RRGGBB`), `trailing` (12 characters), `endsAt`
(Unix ms countdown). All are optional.

`list_notch_apps`, `get_notch_app` and `save_notch_app` install miniapps and are described in [apps.md](apps.md).

### Socket messages

One JSON line in, one JSON line out, over `~/Library/Application Support/NotchApps/island.sock`.

```json
{"op": "notch-flight", "params": {"title": "Saved"}}
{"op": "notch-app", "id": "claude-xpomodoro", "method": "artifactSyncRead"}
{"op": "notch-app", "id": "claude-xpomodoro", "method": "artifactSyncWrite", "params": {"state": {}, "flight": {}}}
```

The reply is `{"ok": true, "result": {…}}` or `{"ok": false, "error": "…"}`. Only installed Claude miniapps are
reachable, and only these methods.

### Rules

- **One writer.** The app is the only process that writes the state. The extension never touches the file.
- **Newest wins.** A write whose numeric `ts` is not newer than the saved one is not applied; the saved state comes
  back. A repeated identical write is not applied either, so a retry is safe.
- **Flights are explicit.** A card flies only when a page passes `flight` or calls `fly_to_notch`, and with a write only
  if the write was applied. Nothing is guessed from state, and the frontmost app does not matter. A card starts under
  the pointer, so ask for it from a click.
- **Call budget.** Claude allows an Artifact about 30 connector calls a minute, shared by all its open views, and 8 in
  flight. Pages therefore use one long read (about 2.4 calls a minute per idle view) instead of polling, and retry a
  refused write.
- **Time is derived.** A timer stores its deadline. Each side treats a passed deadline as finished while drawing and
  saves nothing until the user presses something.
- A state is plain JSON of at most 16 KB.

## Adding a flight or sync to another Artifact

Ask Claude in plain words, for example: "make the Save button fly into the notch". Claude calls
`get_notch_artifact_kit` and pastes `notchKit` into the page.

```js
// Flight only: declare the fly_to_notch tool for host:NotchApps.
const notch = notchKit();
button.addEventListener('click', () => notch.fly({ title: 'Saved', icon: 'checkmark' }));
```

```js
// Shared state: declare read_notch_app_sync and write_notch_app_sync.
const notch = notchKit({ appId: 'claude-my-app', initial: { running: false }, onState: draw, onStatus: showStatus });
draw(notch.save({ ...notch.state, running: true }, { flight: { title: 'Started' } }));
```

In xpomodoro, the flight is set in `act()` of `artifact.html`: today only on start and resume.

After changing `kit.js`, copy it into the example and publish the Artifact again (a test fails until you copy it):

```bash
node claude-desktop/examples/sync-kit.js
```

## Build, install, test

Commands run from the repository root, with Node.js and the Swift 6.0.3 toolchain that this Mac builds with.
`script/test.sh` expects another setup (Command Line Tools with the 26.5 SDK) and does not run here.

```bash
export TOOLCHAINS=org.swift.603202412101a PATH="$HOME/Library/Developer/Toolchains/swift-6.0.3-RELEASE.xctoolchain/usr/bin:$PATH" ORC_SWIFT_SDK=/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX14.2.sdk
```

App tests:

```bash
swift test --sdk "$ORC_SWIFT_SDK" --skip-update
```

Extension, kit and example tests (run `npm ci` in `claude-desktop` once):

```bash
npm test --prefix claude-desktop
```

App bundle in `dist/NotchApps.app`:

```bash
bash script/build_and_run.sh --bundle
```

Extension bundle (it runs the extension tests first); open the file with Claude Desktop to install it:

```bash
bash script/build_claude_desktop.sh dist/NotchApps-1.3.0.mcpb
```

After an update, close and reopen open Artifacts and installed Artifact apps: a view keeps its old page until then,
and an old page that polls uses up the call budget of the new ones.

### What the tests cover

| Test file | Covers |
| --- | --- |
| `Tests/OrcTests/ClaudeNotchBridgeTests.swift` | Flights only when asked and only once, socket routing and refusals, the extension's Node client against the app's socket server, a stuck audio probe blocking nobody |
| `Tests/OrcTests/ClaudeMiniAppsTests.swift` | Which write wins, revisions, size and corrupt files, where a flight starts |
| `claude-desktop/test/desktop.test.mjs` | The MCP tools end to end against a stand-in app |
| `claude-desktop/test/notch.test.mjs` | Socket errors, input checks, long reads |
| `claude-desktop/test/kit.test.mjs` | Retries, late flights, permissions, offline presses, hidden pages, sibling views, the call budget |
| `claude-desktop/test/xpomodoro.test.mjs` | Both example pages staying in step; the example carries the current kit |

The Swift socket test is skipped when `node` is not on `PATH`. The tests use temporary folders, not the app's data.

Not covered by automated tests: the animation as drawn on screen, the sound, the miniapp inside the real island, and
Claude's own permission prompts. Check these by hand:

1. Press Start in the installed xpomodoro app: a card flies from the pointer into the notch.
2. Press Pause in the miniapp in the notch: the Artifact and the installed app show the pause.

## When something does not work

| Look at | For |
| --- | --- |
| `~/Library/Logs/Claude/main.log`, lines `[ArtifactHostTools] call` | Each Artifact call and its `outcome` (`rate_limited`, `server_unavailable`) |
| `~/Library/Logs/Claude/mcp-server-NotchApps.log` | Whether the extension started |
| `~/Library/Logs/NotchApps/orc.log` | The app's log (test runs write here too) |
| `~/Library/Application Support/NotchApps/Data/<id>/artifact-sync.json` | The saved state |

- **The page says it cannot reach the notch:** open NotchApps; check the extension version in Claude Desktop.
- **No sound, or no volume overlay:** macOS `coreaudiod` may be stuck. `sudo killall coreaudiod`, then reopen
  NotchApps.
- **No flight:** the island must be on and Reduce Motion off; at most three cards are in the air at once.

## What was wrong before, and what changed

| Symptom | Cause | Change |
| --- | --- | --- |
| Start and Pause arrived only sometimes | Every view read the state each 2.5 s, past the 30 calls a minute they share. Claude's log for 2026-11-27 had 222 refused reads and 38 refused writes, and nothing retried them | Long reads; writes are queued and retried |
| Old state replaced newer state | The extension wrote the file blindly, and views saved on their own when a timer ended | The app is the only writer, the newest `ts` wins, nothing saves on a timer |
| No flight from the installed Artifact app | The running build flew only while Claude's own window was in front, and the installed app is another app | The page asks for the flight; the frontmost app is not checked |
| The island froze at launch | A stuck `coreaudiod` blocked the first Core Audio call on the main thread | The first call runs in the background; sound waits until audio answers |
