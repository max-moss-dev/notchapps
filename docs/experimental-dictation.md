# Experimental: on-device dictation ("Grunt")

Prototype in `experimental/grunt/`. Separate package, not in the main build. Figures marked **(unverified)** are
from memory or a single non-official source.

## Engine comparison

| Option | Size on disk | Speed (Apple Silicon) | Accuracy | Languages (Ukrainian / English) | Integration |
|---|---|---|---|---|---|
| WhisperKit **tiny** | ~52–66 MB (tiny / tiny.en) | fastest; M1 tiny.en benchmark entry exists, unit unclear | earnings22 WER 8.91% (tiny), 6.76% (tiny.en) | multilingual; Ukrainian poor at this size **(unverified)**; English ok | Swift package, CoreML |
| WhisperKit **base** | ~145 MB | fast; no M1 entry found | earnings22 WER 6.14% (base), 4.79% (base.en) | multilingual; Ukrainian weak **(unverified)** | same |
| WhisperKit **small** | ~483 MB | slower, still fine for short clips; an M2 Pro entry exists | earnings22 WER 4.03% | multilingual; best of the three for Ukrainian **(unverified, no per-language WER found)** | same |
| Apple SpeechAnalyzer / SpeechTranscriber (macOS 26+) | system-managed | designed for real time, on-device | not measured | launch list was en, zh, yue, fr, de, it, ja, ko, pt, es: **no Ukrainian found**; check `SpeechTranscriber.supportedLocales` on a real Mac | first-party, no model to ship; needs macOS 26 |
| whisper.cpp | ggml tiny 75 MiB, base 142 MiB, small 466 MiB | optional Core ML encoder gives >3x over CPU on Apple Silicon | same Whisper weights, similar to WhisperKit | same as Whisper | C library, more glue code in Swift |
| Parakeet TDT 0.6B v3 (CoreML via FluidAudio) | 0.6B params; disk size not verified | ~110x real time on M4 Pro batch (community card) | avg English WER 6.34% (NVIDIA card); no Ukrainian WER | 25 European languages incl. Ukrainian per model card | FluidAudio Swift package, macOS 14+ |

WER figures are WhisperKit's published earnings22 results; they say little about short, noisy dictation clips.
Whisper tiny/base reportedly degrade badly on noisy audio (one May 2026 personal benchmark, low confidence).

## Recommendation

1. Start with **WhisperKit `openai_whisper-base`** (this prototype's default), or `small` if latency is acceptable. Set `GRUNT_LANGUAGE` explicitly for mixed Ukrainian/English use.
2. If Ukrainian quality matters, test **Parakeet v3** next: it lists Ukrainian natively and is small and fast. Needs a real-speech test by Max.
3. Skip SpeechAnalyzer unless the Mac is on macOS 26 and `supportedLocales` includes `uk`.
4. whisper.cpp only if we want to drop CoreML/Swift package weight; no accuracy gain.

## Name suggestions

Grunt (current), Hum, Mumble, Ugh, Oog.

## Caveats found while building

- WhisperKit ≥ 0.15 needs a Swift 6 toolchain via swift-jinja; pinned to 0.13.1 for Xcode 15.2.
- Dev Mac is Intel (x86_64, macOS 13.7), so speed numbers on this machine will not match Apple Silicon; the package declares macOS 14+, and the build succeeded here anyway.
