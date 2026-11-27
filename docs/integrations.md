# Integrations: the recipe

An integration is one outside app or system event shown in the notch. Each is one Swift file in `Sources/Orc/Integrations/`, listed once in `IntegrationRegistry.all`.

## Pieces

- `Integration` (Integration.swift): `id` (stable, never renamed), `name`, `icon`, `summary`, `category`, `auth`, `isAuthorized`, `authorize()`, `disconnect()`.
  - `auth`: `.none` (system events), `.permission` (a macOS prompt), `.token(help:url:)` (a personal token the user pastes; saved by `IntegrationCredentials` in a 0600 file under `NotchApps/Credentials`).
- `TaskIntegration`: adds `fetchTasks() -> [IntegrationTask]` and `complete(id)`. The runner (`IntegrationRunner`) polls every 60 s and on wake, turns tasks into island rows with `TaskRows` (one activity per task, source = `sourceID`), and routes the Done and Open buttons back.
- Other kinds (calendar events, now playing, battery) publish their own activities with `IslandService.shared.update(appID: sourceID, key:, content:)`; add a protocol next to `TaskIntegration` when a second integration of the same shape appears.
- Settings → Integrations lists every registered integration by category, with the switch, permission button or token field. Nothing else to write for the UI.

## Adding one (checklist)

1. New file `XyzIntegration.swift`; pick `id`, `category`, `auth`.
2. Keep parsing in `nonisolated static` functions and test them in `Tests/OrcTests/IntegrationTests.swift` with a sample response.
3. A macOS permission needs its usage string in `script/lib/bundle.sh` (Info.plist).
4. Add it to `IntegrationRegistry.all`.
5. Check by hand: switch on in Settings, row appears in the open island, Done works, wrong token shows an error under the card.

## Rules

- Official APIs and OS APIs only. No scraping, no embedding another service's web player.
- Never log tokens. Errors shown to the user come from `IntegrationError` or the service's own message.

## Flying into the notch

A thing that starts (a song, a new task) can fly into the notch instead of just appearing:
`await IslandFlight.fly(from: FlightSource.rect(forBundleIDs: [...]), picture: nil, sourceID: sourceID, landing: (key, content))`.
The card lifts from the app's frontmost window (else a small card at the top centre), morphs into the island status and lands as the announcement with a sound. The source's updates are held until it lands; Reduce Motion skips the flight but keeps the sound.

- Event or timer sources conform to `StatusIntegration` (`start`/`stop`; see `SpotifyIntegration`, `BrowserMusicIntegration`).
- A `TaskIntegration` sets `flyBundleIDs` and a task new since the last poll flies in (the first poll never does).
- Browser media comes through the NotchApps extension (`browser-extension/`, `BrowserMediaBridge`); see its README.

## Claude artifacts

An artifact (a page published on claude.ai) can start a timer in the notch: `ArtifactTimerIntegration` ("Claude artifact timer" in
Settings → Integrations → Tasks, off until switched on) plus `browser-extension/chromium/artifact.js` (extension 0.11+, runs in the top frame of
claude.ai). The artifact runs in an iframe and talks to the top window:

```js
top.postMessage({ __notchappsArtifact: 'hello' }, '*')   // is the extension there? answer: { __notchapps: 'artifactState', ready: true, running }
top.postMessage({ __notchappsArtifact: 'start', id, title, rect: {x, y, w, h}, inner: {w: innerWidth, h: innerHeight} }, '*')
top.postMessage({ __notchappsArtifact: 'stop' }, '*')
```

`rect` is the clicked button in the artifact's own viewport; the card flies from it. The page hears `artifactState` again when the
timer starts or stops, also when Stop is pressed in the notch. One timer per tab, and starting a task timer elsewhere stops it
(`TaskTimerCoordinator`). Only iframes of the claude.ai page itself are heard. Example page: `browser-extension/artifacts/task-timer.html`.

