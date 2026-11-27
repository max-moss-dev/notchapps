# Apps

NotchApps ships its apps inside the app bundle. Each app is one island page: it lives in the notch, with no window,
no tab and no backend. Apps are not loaded from anywhere else.

| Folder | Name | What it does |
| --- | --- | --- |
| `Apps/pomodoro` | Pomodoro | Focus and break timer. The closed island counts down; a finished session waits in the island. |
| `Apps/running-apps` | Memory & CPU | CPU and memory now and the top apps. Kept in the island (pin), the closed notch shows CPU. |
| `Apps/artifacts` | Artifacts | The Claude artifacts your Claude Code sessions publish, newest first; a row opens the artifact in the browser. Filled by a Claude Code hook (docs/surfaces.md, Outside programs). |
| `Apps/notes` | Tasks | To-dos with timers. The running task counts up in the closed island and in the day tracker. |

The folder names and manifest ids stay those of the Orc apps they replace, so their saved data carries over:
Pomodoro's local storage, and Notes' `notes.json`, whose open to-dos Tasks imports once.

## Where things are

- Source: `Apps/<folder>/` in this repo: `manifest.json`, `island.html`, `css/`, `js/`.
- Bundle: `script/lib/bundle.sh` copies `Apps/` to `NotchApps.app/Contents/Resources/Apps/` (read only).
- Data: `~/Library/Application Support/NotchApps/Data/<folder>/` (`notch.getAppState` / `setAppState` write `state.json`
  there). Local storage is per app (`WKWebsiteDataStore(forIdentifier:)` from the manifest id).
- Loader: `AppStore.reloadRuntimeMiniApps`, `AppStore.appsRootURL`.
- Bridge: `window.notch`, injected by `RuntimeWebAppHostView`; calls go to `RuntimeBridgeDispatcher`.

## Rules for an app

- `manifest.json`: `schemaVersion` 1, `entry` and the island surface both `island.html`, no `backend`.
- The page is transparent, light text on the black island, 380 px wide, no horizontal scrolling or sideways drags
  (a two-finger swipe switches apps). It sizes itself with `notch.island.resize(height)` (60–480).
  Big view (pin icon in the island, or a pinch outward): the island becomes a large fixed window (780 × 660 page). The host
  fixes the page height then, so ignore `resize`; `await notch.island.view()` gives `{big}` and `notch.island.on('view', ...)`
  fires on change: toggle a `big` class on `<html>` and let the page fill `100vh`. Time's `notch.tracker.open(source)` brings
  a logged task forward (the page of a mini app then gets a `focus` event with the activity `key`).
- Load `css/notch.css` first: the shared island look (buttons, segmented control, switch, inputs). Each app keeps its own
  copy, since a page can only read its own folder.
- No libraries, no network for the UI; plain scripts.
- Settings that the user changes live inside the page (Pomodoro's durations) and are saved with `notch.settings.set`
  (declared in the manifest's `settings`).
- Closed island status: `notch.island.update({...})` when it changes, `notch.island.end()` when nothing runs and on
  `pagehide`. Timers send `startedAt` / `endsAt` or a `trailing` clock; see `IslandContent`.

## `window.notch`

`environment`, `invoke`, `getCPUUsage`, `getMemoryUsage`, `getActiveApps`, `getAppIcon`, `performActiveAppAction`,
`getAppState`, `setAppState`, `readDataFile(name)` (a `.json` file in the app's data folder), `copyToClipboard`, `openURL`,
`notify`, `surfaces`, `surface(zone)`, `island`, `app.open`, `connections`, `settings`. Calls that need a permission check
the manifest's `permissions`.

## Working on an app

```bash
NOTCHAPPS_APPS_DIR="$PWD/Apps" dist/NotchApps.app/Contents/MacOS/NotchApps
```

With `NOTCHAPPS_APPS_DIR` set, apps load from that folder and reload when a file changes. `node --check` every script;
`Tests/OrcTests/BundledAppsTests.swift` checks the manifests. The pages also run in a browser with a stub `window.notch`.
