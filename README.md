# Pocket Narrator

Offline text-to-speech for iPhone and iPad. Everything runs on the device.
Full plan: [`docs/TTS-App-Build-Spec.md`](docs/TTS-App-Build-Spec.md) · Owner steps: [`docs/SETUP-GUIDE.md`](docs/SETUP-GUIDE.md)

## Status

All 7 steps are **written**. Nothing has been compiled with Xcode yet (it was built on a Linux machine), so the
first CI run will likely show some compile errors to fix.

| Step | What | Status |
|---|---|---|
| 1 | Starry black UI, Kokoro (bundled FP16) speaking, precision picker with sizes | Written |
| 2 | Long text: chunking, play-while-generating or save-only, Library, export AAC/ALAC/WAV, TXT/PDF/RTF import, call interruptions | Written |
| 3 | My Models, background downloads with SHA-256 checks, Wi-Fi only, sizes everywhere, bundled sample clips | Written |
| 4 | Pro subscription, $4.99 a month or $29.99 a year, with 7-day free trial (StoreKit 2), Restore, Manage Subscription, entitlement checks, local StoreKit test file | Written |
| 5 | Rewarded ads (AdMob + consent + ATT): 1 ad = 1 try ≤ 500 chars, installed-but-locked models | Written (Google test IDs) |
| 6 | ZONOS3-Mini (on, 8-bit, weights on HydroLabs) and VoxCPM2 (on, MLX, 8-bit and FP16, 8 preset voices) | Written → [`docs/PRO-MODELS.md`](docs/PRO-MODELS.md) |
| 7 | Onboarding, Acknowledgements, privacy policy, review notes, listing draft, fastlane + TestFlight workflow | Written |
| 8 | Pro extras: import Piper voices and ZONOS fine-tunes, your own voice from a recording | Written |
| 9 | Release polish: privacy manifest, lock screen controls, long save-only readings in the background (iOS 26), resumable downloads, draft autosave, number/short-form reading, MP3 export (default), yearly plan, rating prompt, favorite and recent voices, memory badges | Written |
| 10 | Pro queue: line up texts, each read with the voice chosen when added, saved to Library one after another; survives relaunch (paused) | Written |
| 11 | Native Mac app (`PocketNarratorMac` target, macOS 26+, Apple silicon): same code, sidebar, exports to Downloads, no ads; same bundle ID for one Pro subscription everywhere. Readings now play once they're fully made ("play while it's being made" is an option, off by default) | Written |

Version 1.0.0. Only the build number goes up with each TestFlight upload.

## Project layout

```
App/
  Engine/     SpeechEngine protocol, Kokoro / ZONOS3 / VoxCPM2 engines, streaming player, generation job, exporter
  Stores/     ModelStore + DownloadManager, ProStore (StoreKit 2), AdsManager (AdMob), LibraryStore
  Views/      Speak, Voices, Library, Settings, My Models, Pro, Onboarding, Acknowledgements, star field
  Support/    settings, config (IDs to replace), voice catalog, device info, theme
Packages/TTSCore/   Pure-Swift logic + 38 tests (runs on Mac, Linux, Windows)
Resources/Samples/  17 pre-made sample clips (real model outputs)
StoreKit/           Products.storekit — test both Pro plans and the free trial in the simulator, no account needed
scripts/            fetch_kokoro.py (bundled model), make_samples.py, ci_simulator.sh
fastlane/           TestFlight lane (App Store Connect API key, no Mac needed)
.github/workflows/  ios.yml (tests + simulator build + screenshots), testflight.yml (manual)
docs/               spec, setup guide, Pro models, privacy policy, review notes, listing, acknowledgements
project.yml         XcodeGen (the .xcodeproj is generated, not committed)
```

## Testing without a Mac

- **Core logic on any PC:** install Swift from swift.org (Windows installer exists), then
  `swift test --package-path Packages/TTSCore`.
- **The app:** push to GitHub → Actions builds it on a cloud Mac, runs it in an iPhone simulator, uploads
  screenshots and the build log.
- **On your iPad/iPhone:** Actions → TestFlight → Run workflow (after setup-guide step 6).

## For the coding agent

- Read `docs/TTS-App-Build-Spec.md`. The owner is not technical: plain language, ask only when blocked.
- First job: make CI green. Expect fixes in: AdMob/UMP Swift names (SDK v12 / UMP v3), Swift 6 compiler
  strictness, SwiftUI API details. Don't change behaviour while fixing.
- Engines are blocking and not thread-safe: `GenerationController` calls them from one detached task at a time.
- One model in memory at a time; Kokoro loads offline from `BundledModels/Kokoro-FP16` (folder reference).
- IDs to replace before release are all marked `TODO(owner)` (project.yml, AppConfig.swift, Products.storekit, Appfile).
