# Plan: Codex detection, Try-on app, extensible drop zone

Status: proposal for Max. Nothing here is built except the "Connected" notice (see the end).

## What we want

1. Chubi notices that the Codex CLI is installed and turns on apps that need image generation.
2. A **Try-on** app: keep a few character/people photos, drag a product image (clothes, accessory) from the browser onto one, and Codex returns the character wearing it.
3. Apps can add their own targets to the notch drop zone, so one drag picks the place: Media, Try-on, or a specific character inside Try-on.

## 1. Codex detection (small, do first)

- `CLILocator.find("codex")` already searches `~/.nvm/.../bin`, Homebrew, `~/.local/bin` and the Codex.app bundle. On Max's Mac it is `~/.nvm/versions/node/v24.3.0/bin/codex` (v0.144.5).
- New `CodexService` (`Services/CodexService.swift`), `@MainActor ObservableObject`:
  - `status`: `.missing`, `.installed(path, version)`, `.needsLogin`.
  - Installed: `CLILocator.find`, then `codex --version` (2 s timeout).
  - Logged in: `~/.codex/auth.json` exists. No token is ever read, only existence.
  - Re-checked on app launch, when the island opens, and every 60 s while Try-on is open.
- `NativeApp.tryOn` is listed in the launcher only when `status` is `.installed`. When `.missing` it shows a disabled tile "Needs Codex" with a link; no hidden failures.
- Settings, Integrations: one row "Codex" with the status and path (same card style as the others).

## 2. How Codex is invoked for images

Codex CLI exposes `codex exec` (non-interactive) with `-i/--image <FILE>` for input images, `-C` for working dir, `--skip-git-repo-check`, `-o <file>` for the last message and `--json` for events. Memory note: image generation works with `gpt-5.6-sol`.

Per try-on job:

1. Make a job folder `~/Library/Application Support/Chubi/TryOn/jobs/<id>/` and copy the character photo and product image into it as `character.jpg`, `product.jpg`.
2. Run (via `Process`, env from `CLIEnvironment.build`, cwd = job folder):
   `codex exec --skip-git-repo-check -C <job> -m gpt-5.6-sol -s workspace-write -i character.jpg -i product.jpg --json -o last.txt "<prompt>"`
3. Prompt (fixed template): "Image 1 is the person, image 2 is the product. Generate one image of the same person, same face, pose and background, wearing/holding the product from image 2. Save it as result.png in the current folder. Reply only with the file name."
4. Success = `result.png` exists and decodes. Stream `--json` lines for a "working…" status; hard timeout 4 min; Cancel kills the process.
5. Result is saved in the character's gallery and also put on the shelf.

**Risk / to verify first (30-minute spike before any UI):** that `codex exec` can really write an image file with this prompt on Max's version, how long it takes, and what it costs against his plan. If it cannot, fallback is the image-generation API with a key (see questions).

Everything goes through one small `ImageJob` protocol (`run(inputs, prompt) async throws -> URL`) so the backend (Codex CLI, API) can change without touching the UI.

## 3. Try-on data model

Stored in `~/Library/Application Support/Chubi/TryOn/` (same pattern as `ShelfStore`: JSON index + files, 4 GB-style guards).

```
TryOnCharacter { id, name, photo (file), createdAt }
TryOnResult    { id, characterID, productFile, resultFile, prompt, createdAt, state(running|done|failed), error? }
```

`TryOnStore` (`@MainActor`, like `ShelfStore`): `characters`, `results`, `addCharacter(photo:name:)`, `removeCharacter`, `submit(product:for:)`, `cancel`, `results(for:)`.

Photos are copied into the store (never referenced in place) and stay on the Mac; only the job folder's two images go to Codex.

## 4. Try-on UI

A native island app (`IslandTryOnApp.swift`, like `IslandMediaApp`):

- **Top row:** character avatars, a `+` tile (choose or drop a photo, ask for a name).
- **Selected character:** big preview, below it the last results as a strip (reuse `IslandCaptureStrip`-style thumbnails and `IslandThumbnails` Quick Look cache).
- **Drop product here:** a drop area on the selected character (also works inside the app by `.onDrop` like `IslandTaskPanel` already does). Dropping starts a job: a spinner chip in place of the result, then the image.
- Result actions: copy, drag out (reuse the shelf's drag-out), save to Files, "try again", delete.
- Not available state: when Codex is missing, show how to install it.

Dragging an image from a browser gives either a file URL or raw bytes; `IslandDropPasteboard.items` already normalises both (`.file`, `.media` with bytes, `.link`). A page link without bytes is downloaded first (reuse `ShelfStore.add(link:)` rules).

## 5. Extensible drop zone

Today: the helipad (`IslandHelipad.swift`) slides out when a drag nears the notch; letting go calls `IslandService.park(items)` which always goes to the shelf. `IslandHostingView` receives the drop; `acceptsShelfDrop(at:)` decides if the pointer is over the pad.

Change: the pad shows a **list of targets** instead of one.

```swift
struct DropTarget: Identifiable {
    let id: String            // "media", "tryon:<characterID>"
    let appID: String         // owning native app
    let title: String         // "Media", "Try-on", or the character's name
    let icon: String / thumbnail
    let accepts: ([IslandDropItem]) -> Bool   // e.g. Try-on wants images only
    let perform: ([IslandDropItem]) async -> Void
}

protocol DropTargetProvider {   // implemented by native apps
    @MainActor func dropTargets(for items: [IslandDropDescriptor]) -> [DropTarget]
}
```

- `IslandService.dropTargets` collects from the providers (Shelf is the default one, Try-on is the second; the registry is a plain array in `NativeApps`, so a future web app could declare targets in its manifest).
- Only targets whose `accepts` says yes for the carried items are shown, so a PDF never offers Try-on.
- Layout: the pad grows into a short row of tiles under the notch (Shelf first, then Try-on). Hovering Try-on expands it into the characters (second row). The tile under the pointer is "armed" (the same `armed` flag, now carrying a target id). Releasing runs that target's `perform`.
- `performDragOperation` stops calling `park` directly and calls `service.drop(items, on: armedTargetID)`; Shelf's `perform` is the old `park`.
- Needs work in `IslandHelipad` (state: `targets`, `armedTarget`), `IslandService.acceptsShelfDrop` (hit-test per tile rectangle), and the pad's SwiftUI view in `IslandFilesShelf.swift` (tiles + hover expand).
- Keep the pad small: at most 3 top tiles and 5 characters, then "more…".

## Phases

| Phase | What | Size |
|---|---|---|
| 0 | Spike: run `codex exec` with two images and a prompt by hand; check output, time, cost | 0.5 d |
| 1 | `CodexService`, Settings row, launcher gating | 0.5 d |
| 2 | `TryOnStore` + `ImageJob`/Codex runner + tests (fake runner) | 1 d |
| 3 | Try-on app UI (characters, results, drop inside the app) | 1.5 d |
| 4 | Drop target API + pad UI + Shelf/Try-on providers | 2 d |
| 5 | Polish: notifications on finish, cancel, retry, onboarding text | 0.5 d |

Phases 1 to 3 are useful without phase 4. Phase 4 is the riskiest UI work (pointer hit-testing on a non-activating panel).

## Risks

- Codex image generation through `exec` may be slow, flaky or unavailable on some plans; spike first.
- Likeness and clothing quality vary; first results may disappoint, so keep "try again" cheap.
- Likeness of real people: photos stay local, but they are sent to OpenAI via Codex. Say so in the first-run text.
- Browser drags: some sites give only a link or a webp/avif; need conversion to PNG/JPEG before sending.
- Pad hit-testing: the island panel ignores the mouse except over the pad; many tiles means a bigger hit area to maintain.
- Sandbox: a Process run from the app needs the Codex CLI to be allowed; Chubi is not sandboxed today, so fine.

## Reuse

- `CLILocator`, `CLIEnvironment`, `ContainerToolsService` (Process with timeout) for running Codex.
- `ShelfStore` (copy-in files, JSON index, safeName, size guards) as the model for `TryOnStore`; results can also be added to the shelf.
- `IslandHelipad` + `IslandDropPasteboard` + `IslandHostingView` for the drop zone; `IslandFilesShelf.swift` for the pad view, drag-out and `IslandThumbnails`.
- `IslandMediaApp.swift` / `NativeApp` enum / `NativeAppKit.swift` for app structure and launcher registration.
- `AppNotices.shared.post` for "result ready" notices.
- `Integration` / `IntegrationRunner` are for accounts and timers; Codex is a local tool, so it is a service plus a Settings row, not an Integration.

## Questions for Max

1. Should Try-on go through the Codex CLI only, or also support an API key as a fallback if the CLI cannot make images?
2. Is "people photos" only for you, or may others use it? (decides whether to show the "photos go to OpenAI" notice on every run.)
3. Which targets in the pad: always Media + Try-on, or let each app choose to show only when relevant (images only)?
4. How many characters should the pad show before "more"?
5. Should a finished result open the notch with a preview, or stay quiet and only notify?
6. Do I run the phase 0 spike on your Mac now (it spends a little of your Codex usage)?

## Done now: "Connected" notice

When the Claude extension finishes installing, the notch shows "Chubi is connected to Claude". `ClaudeInstallWatcher` remembers the first read, and when the state flips from not added to added it posts through `AppNotices` (island, or macOS banner if the island is off). After you press Install, it polls every 3 s for up to 10 minutes, so the notice comes even though the island closes. An extension that was already there at launch does not announce itself. Changed: `Services/ClaudeInstallState.swift`, `Views/IslandClaudeInstall.swift`. Not compiled (no Swift toolchain here): please rebuild with `script/build_and_run.sh`.
