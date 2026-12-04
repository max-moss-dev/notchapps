# Grunt (experimental)

Hold **Fn (globe)** → talk → release → text appears in the focused field of the frontmost app.
On-device transcription with [WhisperKit](https://github.com/argmaxinc/WhisperKit). Menu-bar only (🗿).

Standalone SwiftPM package. **Not** part of the Chubi build or release. Working name "Grunt" (alts: Hum, Mumble).

## Run

```bash
cd experimental/grunt
swift build
swift run Grunt      # or .build/debug/Grunt
```

First launch downloads the Whisper model from Hugging Face (base ≈ 145 MB) and compiles it for the
Neural Engine/GPU; this can take a minute. The pill shows "Loading model…" until ready.

Note: WhisperKit is pinned to `0.13.1` because newer releases pull in `swift-jinja` 2.x, which needs
the Swift 6 toolchain (the dev Mac has Xcode 15.2 / Swift 5.9). Bump the pin if you build with Xcode 16+.

## Permissions (granted to the *terminal* when using `swift run`, or to the binary if bundled)

| Permission | Why |
|---|---|
| Microphone | record audio |
| Input Monitoring | detect the Fn key (CGEventTap / global monitor) |
| Accessibility | send Cmd+V / AX text insertion into other apps |

After granting, restart Grunt. If Fn does nothing, check Input Monitoring first.

## macOS Globe key setting

System Settings → Keyboard → **"Press 🌐 key to: Do Nothing"**. Otherwise a tap/hold opens the emoji picker
or system Dictation alongside Grunt.

## Behaviour

- Fn held ≥ 250 ms starts recording (shorter = ignored, so normal Fn use is unaffected).
- On release: transcribe, then insert. Insert = save pasteboard → set text → simulate Cmd+V → restore pasteboard (0.4 s later).
- `GRUNT_AX=1` tries Accessibility `kAXSelectedTextAttribute` insertion first (some apps accept it silently without inserting, so it is opt-in).

## Config (environment variables)

| Var | Default | Notes |
|---|---|---|
| `GRUNT_MODEL` | `openai_whisper-base` | e.g. `openai_whisper-tiny`, `openai_whisper-tiny.en`, `openai_whisper-small` |
| `GRUNT_LANGUAGE` | auto-detect | `en`, `uk`, … Setting it is faster and more accurate for short clips |
| `GRUNT_AX` | off | `1` = try AX insertion first |
| `GRUNT_HOLD_MS` | `250` | hold threshold |

## Tested / not tested

Compiles with `swift build`. Not run end to end: microphone, Input Monitoring and Accessibility prompts and
real dictation need a person at the Mac. Not yet bundled as an `.app` (no Info.plist, so no `LSUIElement`
or `NSMicrophoneUsageDescription`); `swift run` works because the terminal owns the mic permission.
For a double-clickable build, wrap the binary in a bundle with those keys.

See [../../docs/experimental-dictation.md](../../docs/experimental-dictation.md) for model comparison.
