# Pocket Narrator: handoff for a new session (Dec 16, 2026)

Read this first. Then docs/LAUNCH-DAY.md and docs/SETUP-GUIDE.md.

## The owner
Non-technical. Wants short, plain-language answers, few questions. Builds on a Windows PC (RTX 5070 Ti) and an
M5 iPad Pro; tests in Swift Playgrounds on the iPad. No Apple Developer account yet ("I'll text you when I get it").
GitHub repo exists and is empty: starchip942/Pocket-Narrator. **Open question to them: push the code and run a
first unsigned GitHub build now?** (not answered yet).

## The app
English text-to-speech for iPhone, iPad and a native Mac app (macOS 26, Apple silicon). Version **1.0.0: don't
change it until the owner says so.** Audience: beginners and YouTubers. SwiftUI + XcodeGen (`project.yml`),
shared logic in `Packages/TTSCore` (pure Swift, has tests).

Models:
- **Kokoro** (free, bundled FP16, iPhone 11+). Default voice **am_adam (Adam)**.
- **ZONOS3-Mini** is not in 1.0: its Swift package is macOS-only and needs an mlx-swift version that conflicts with speech-swift. See project.yml. The app hides it everywhere when it is not compiled in.
- **VoxCPM2** (Pro, MLX int8 or bf16; 8 preset voices cloned from bundled clips).
- **Imports** (Pro): English Piper voices from a Hugging Face link or files (sherpa-onnx 2.0.4). ZONOS model folders are not importable in 1.0.

Money: free = Kokoro, 10,000 characters per reading. Pro = $4.99/month or $29.99/year, 7-day free trial;
Pro voices, no length limit, your own voice, imports, queue, no ads. Rewarded ad = 1 Pro try up to 500 characters
(iOS only, Google test IDs until AdMob is set up).

## Owner's decisions (keep these)
- Starry black background, stars drifting slowly, see-through UI over the stars. Accent: champagne gold #F2CC85.
- Fixed bottom tab bar on iPhone/iPad: Create, Voices, Library, Settings. Sidebar on Mac.
- Copy: private, "No filters", "Free & Unlimited". Never "on device". No hype, no exclamation marks, no em dashes,
  no AI-sounding filler. Short, terse UI labels (like "31 Voices", not "This link has 31 voices. Pick one.").
- Precision labels: "FP32 (Highest Quality)", "FP16 (High Quality)", "FP8 (Compact)".
- Memory badges: yellow = tight fit, red = won't run (blocked).
- Samples made with full-quality models; the app doesn't mention it.
- MP3 is the default export. Readings are made fully, then played (streaming is an off-by-default setting).
- No "I have permission" switch for your own voice (one grey line under Your Voices stays).
- No account system. ElevenLabs API-key idea: maybe in 1.1, not 1.0.
- Translation/transcription for tourists is a **2.0 idea still being thought about: don't build or advertise it.**
- Don't send the Swift Playgrounds zip after every change; only when asked. The Playgrounds copy is built
  without Kokoro (`python3 scripts/make_playgrounds.py --speech-swift <speech-swift checkout> --out <dir>`;
  add `--with-kokoro` to include it).
- Don't store tokens anywhere. (The owner once pasted an HF token; it was used once and never saved.
  Suggest they make a new one.)

## Recent work (this session)
- **Hugging Face import made robust:** folder links give a voice list; best quality is picked automatically;
  friendly errors (private, gated, typo, offline, busy with one retry); SHA-256 checks; duplicate detection;
  "already in the app" for Kokoro/VoxCPM2 links. Shared code: `TTSCore/HubImport.swift`, `Imports.swift`.
  Test tool: `tools/importlab` (`swift run importlab <link> [voice] [--download dir]`). Tested on 26 real links.
- **Unknown words fixed for Piper voices** (sherpa-onnx skipped them): respelling (TikTok → Tik Tok, GPU → G P U)
  plus Kokoro's word guesser adds new words to the voice's word list. `TTSCore/PiperWords.swift`,
  `App/Engine/WordGuesser.swift`, `PiperEngine.prepareText`.
- **Your own voice redone:** read a script, Record/Stop, 20–30 s (min 10, stops at 30), Listen back. Recording
  kept on the device + on-device speech recognition transcript. VoxCPM2 is used (ZONOS is off in 1.0).
  Tested with 4 real speakers on Colab: VoxCPM2 + transcript 0.88 similarity = same as the real person;
  ZONOS 0.81 (docs/VOICE-CLONING.md, audio in "Voice clone test.zip").
- **Bug hunt, 11 fixes** (billing grace period, queue item lost on app close, audio session cut-off, stale
  buffer callbacks, orphan files, text encodings, import cleanup race, etc.).
- **Launch prep:** `scripts/set_identity.py` fills bundle ID, Team ID, AdMob IDs, privacy URL, name, email in one
  go. docs/LAUNCH-DAY.md, docs/DEVICE-TEST-CHECKLIST.md. Privacy policy updated (only name + email left).
- **App icon:** gold voice bars on black stars (scripts/make_icons.py). Owner approved it.
- **App Store screenshots:** 7 at 1290×2796 (screenshots/), made by screenshots/make_shots.py (HTML + Playwright +
  Chrome). Newsreader serif headlines, no Pro mentions. Headlines: Paste text. Hear it read. / Fully offline /
  54 voices, free / Export MP3s for your videos / Your voice, from 30 seconds / Download more lifelike voices /
  Use your own models (Or paste a Hugging Face link). Phone screens are reconstructions: swap in real captures
  after the first build. A 2.0 "Translate & Narrate" cover is waiting for a real stock photo from the owner.

## Not verified yet (no Mac here)
Nothing has been compiled for iOS/macOS. The App code only passes `swiftc -parse`; TTSCore passes 79 tests on
Linux. Expect compile errors on the first Xcode build (GitHub Actions workflows are ready: .github/workflows).
Riskiest: MLX packages (VoxCPM2 on mlx-swift), sherpa-onnx and LAME on macOS, Speech
framework use, the word guesser's KokoroPhonemizer calls.

## What's next
1. Owner gets the Apple Developer account → follow docs/LAUNCH-DAY.md; run set_identity.py with their values.
2. (Any time) push to GitHub and fix compile errors from the first CI build.
3. TestFlight → owner goes through docs/DEVICE-TEST-CHECKLIST.md.

## Not in this zip
`BundledModels/` (Kokoro FP16, 320 MB): recreate with `python3 scripts/fetch_kokoro.py`.
Build tools used here: Swift 6.4.3 for Linux (TTSCore tests), Python Playwright + Chrome (screenshots/icons).
