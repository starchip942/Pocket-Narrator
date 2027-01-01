# Pocket Narrator: README and handoff for a new agent (Dec 21, 2026)

Read this whole file first. It replaces the older handoff notes. Everything here is current unless marked otherwise.

## 1. The owner

- Non-technical. Writes in Turkish: answer in Turkish, in short plain language. Ask only when really needed.
- Has a Windows PC (RTX 5070 Ti) and an M5 iPad Pro (iPadOS 27.0.1). **No Mac.** Everything Apple-side is built on
  GitHub Actions macOS runners and tested through TestFlight on the iPad.
- When planning something new, don't build until the owner says to go.
- Never store tokens or keys anywhere (memory, repo, chat). The App Store Connect key (.p8) was never shown in chat;
  the owner put it into the GitHub secret `ASC_KEY_P8` themselves.
- Never write the owner's phone number into the repo, workflows or logs. They type it into App Store Connect.

## 2. The app

English text-to-speech for iPhone and iPad. Paste or import text, pick a
voice, get a reading saved to the Library and exportable.

- **App Store name:** "Pocket Narrator - Offline TTS". **Home screen name:** "Pocket Narrator".
- **Version 1.0.0. Don't change the version number until the owner says so.** Only the build number goes up
  (build number = GitHub run number of the TestFlight workflow). Latest TestFlight build: **21** (Dec 22, with the Pro test switch on).
- **iPhone and iPad only.** The owner dropped the Mac version on Dec 22, 2026: don't add it back.
- **Minimum OS:** iOS 26 / iPadOS 26 (needed for Apple-hosted asset packs, used by Kokoro's optional versions).

### Free vs Pro

- **Free:** Kokoro, all 54 voices, up to **5,000 characters per reading, no ads**. A longer text is read whole after one
  rewarded ad (the owner's wish, Jan 1, 2027).
- **Pro:** $4.99/month or $29.99/year, with **Apple's own 1-week free trial** (introductory offer, so it can't be
  cheated by changing the device clock). Pro = Caramel 2, Phonon and VoxCPM2 voices, no length limit, your own voice (record 10 to 30
  seconds), import voice models (Hugging Face link or files), the reading queue.
- **Rewarded ads:** one ad = one Pro try, up to 500 characters, or one Kokoro reading over the free limit, which starts by
  itself after the ad. That pass belongs to the one text and is used up when it has been read to the end or the person stops it. When there's no
  ad, a message says so: no ad, no long reading and no Pro try (the owner's choice, Jan 1, 2027). Both are in 1.0.
- Product IDs: `com.metesahin.pocketnarrator.pro.monthly`, `com.metesahin.pocketnarrator.pro.yearly`.
- Limits live in `Packages/TTSCore/Sources/TTSCore/Access.swift` (`freeCharacterLimit = 5_000`,
  `trialCharacterLimit = 500`).

### Models

- **Kokoro** (free): the full Kokoro v1.0 ONNX model (csukuangfj/kokoro-multi-lang-v1_0, rev f7b96bb6…; the
  int8 file comes from the int8 repo, rev 57adb37…), run by sherpa-onnx 2.0.4 **on the CPU only** (owner chose no
  GPU). Default voice **Adam (am_adam)**. Voice list = sherpa-onnx's fixed 54-speaker order.
  - FP16 is the default on every device (it sounds the same as FP32, docs/KOKORO-QUALITY.md) and is **inside the
    app** (163 MB; the owner's choice, Dec 22, 2026), so it reads at first launch with no download, also for Apple's
    reviewers, who don't get asset packs ahead of time. It can't be deleted. CI checks this: a fresh install in the
    simulator, which has no asset packs, has to make a reading.
  - FP32 and 8-bit ("FP8 (Compact)") are optional on-demand Apple-hosted packs: `KokoroFP32` (`KokoroFP32/model.onnx`)
    and `KokoroINT8` (`KokoroINT8/model.int8.onnx`). Both are uploaded and processed in App Store Connect. The old
    essential pack `KokoroFP16` is still there for builds up to 21; newer builds don't use it, so don't submit it to Apple.
    Re-run the "Asset packs" workflow only if a model file changes.
  - Kokoro makes 24 kHz audio; LavaSR (`TTSCore/VoiceUpscaler.swift`, 28 MB, CPU) then adds the high sounds it lacks (the owner compared by ear and chose it),
    so readings are 48 kHz. See docs/KOKORO-QUALITY.md. `fetch_kokoro.py` gets it for every build, the TestFlight
    workflow stops if it's missing, CI tests it with the real weights, and `make_samples.py kokoro` uses it too.
  - The FP16 model, voices (voices.bin), tokens.txt, LavaSR and the word guesser are bundled in the app (`BundledModels/Kokoro`, made by
    `scripts/fetch_kokoro.py`, not in git).
- **Caramel 2** (Pro, the default Pro model, listed first): naklecha/caramel-2 by Cloudy, BF16, 2.4 GB, 48 kHz, run by
  our own Swift port (`Packages/CaramelTTS`). 2 voices, no tones (owner's choice). Keep its NOTICE and the credit to Cloudy.
- **Phonon** (Pro, light): Gradium's phonon-31m-en, 117 MB, Core ML through their Swift package, 41 voices, runs on every
  device. Only the 31m version may be used in a paid app. See docs/PRO-MODELS.md.
- **VoxCPM2** (Pro): MLX (int8 or bf16), 8 preset voices cloned from bundled clips. Default voice **Arthur**.
- **Imports** (Pro): English Piper voices (sherpa-onnx) from a Hugging Face link or files.
- **ZONOS3-Mini is removed from 1.0** (its package is macOS-only and conflicts with speech-swift). The code is
  still there but not compiled in, and the app hides it everywhere.

### How Kokoro reads text (important, took many rounds to get right)

0. The 8 British voices (bf_, bm_) use misaki's British dictionaries (gb_gold/gb_silver, from GitHub by `fetch_kokoro.py`);
   words only known in American go through `TTSCore/BritishSounds.swift`. All other voices read American.
   Every voice, imported ones too, comes out at -16 LUFS (`VoiceMastering`).
1. `TTSCore/MisakiG2P.swift`: a Swift port of misaki, Kokoro's own English G2P, using its us_gold/us_silver
   dictionaries: small-word rules (the/a/an/I/to/in/used), -s/-ed/-ing stems, capital stress, spelling out
   proper nouns, hyphen stress, curly quotes. Word classes come from Apple's NLTagger mapped to Penn tags
   (`WordGuesser.tags(for:)`). Unknown words go to speech-swift's small BART guesser. Matches real misaki on
   39 of 40 test sentences with the same tags (34 of 40 with NLTagger's tags).
   Names and words misaki lacks (Kevin, Microsoft, iPhone; 29,000 of them) come from `Resources/Words/extra_words.json`,
   made by `scripts/make_extra_words.py`. `TTSCore/Homographs.swift` picks the right reading of "read", "live", "lead",
   "used to" and the like from the words around them.
2. Before that, `TTSCore/TextNormalizer.swift` and `SpokenForms.swift` write out numbers, dates, times, prices, short
   forms, Roman numerals and model numbers, and clean up pasted Markdown and HTML. Every model uses this.
3. The sounds go straight to sherpa-onnx (`SherpaOnnxGenerationConfigSwift.phonemeCodepoints`), **a few whole sentences
   per pass** (`TTSCore/KokoroPhrasing.swift`). Don't split into clauses or tiny sentences: it sounds muffled.
4. **Never touch the audio inside a pass, and keep `silenceScale: 1`.** sherpa-onnx's default (0.2) deletes most of each
   natural pause. An older `PauseShaper` then guessed where pauses belonged, and 4 in 10 landed inside a word
   ("twel...ve p.m."). See docs/KOKORO-QUALITY.md.

Files: `App/Engine/KokoroEngine.swift`, `App/Engine/WordGuesser.swift`, `TTSCore/MisakiG2P.swift`,
`TTSCore/{Homographs,KokoroPhrasing,TextNormalizer,SpokenForms}.swift`, each with tests.

## 3. Owner's design and copy rules (keep these)

- Starry black background with slowly drifting stars, see-through UI. Accent champagne gold **#F2CC85**.
- Bottom tab bar on iPhone/iPad: **Create, Voices, Library, Settings**. The tab bar sits *below*
  the content in a VStack (not `safeAreaInset`), which fixed lists bouncing back before their last rows.
- Pro mark: a faceted gold gem (`App/Views/ProGem.swift`), not a square.
- Voices tab: each model is a collapsed row that expands downward when tapped. No taglines.
- Pro page: no "Works here" device section, no "Pro isn't offered here" gate. Pro is always buyable.
  "Import voice models" is listed as a benefit.
- Copy: say private, "Free & Unlimited". Don't advertise "No filters" (owner removed it Dec 22, 2026: App Review risk). **Never say "on device"** in UI or marketing. No hype, no
  exclamation marks, no em dashes, no AI-sounding filler. Short labels.
- Precision labels: "FP32 (Highest Quality)", "FP16 (High Quality)", "FP8 (Compact)".
- MP3 is the default export. Readings are fully made, then played. "Play while it's being made" was removed on Dec 21, 2026.
- No account system. Translation/transcription are 2.0 ideas: don't build or advertise them.

## 4. Identity and accounts

| What | Value |
|---|---|
| Bundle ID | com.metesahin.pocketnarrator |
| Asset downloader extension | com.metesahin.pocketnarrator.AssetDownloader |
| App Group | group.com.metesahin.pocketnarrator |
| Team ID | C295W4CBW6 (account holder ETHEM SAHIN) |
| App Apple ID | 6848288358 |
| API Key ID / Issuer ID | CQ3R5ZPBYV / 5dff282a-8669-4a3f-b266-3dc802c2cb09 (key itself only in secret ASC_KEY_P8) |
| Apple emails go to | metesahin10@gmail.com (readable with the Gmail connector) |
| Contact email (privacy, support, App Review) | tamamdirsutuck@gmail.com |
| GitHub repo | starchip942/Pocket-Narrator |
| Website (Hugging Face static Space) | HydroLabs/pocket-narrator → https://hydrolabs-pocket-narrator.static.hf.space/index.html |
| Privacy policy | https://hydrolabs-pocket-narrator.static.hf.space/privacy.html (source: docs/privacy-policy.md) |
| Bug reports, suggestions and crash reports | Cloudflare Worker and D1 database, both `pocket-narrator-feedback` (source: server/feedback). The owner reads them on its private page |
| Terms of Use | Apple's standard EULA |
| Subscription group | "Pro" (display name "Pocket Narrator Pro"); yearly ID 6849150220, monthly ID 6849153649 |

## 5. Project layout

```
project.yml          XcodeGen. Targets: OfflineVoices (the app) and AssetDownloader
                     (Background Assets extension). .xcodeproj not committed.
App/
  OfflineVoicesApp.swift   app entry, tab layout (VStack + AppTabBar)
  Engine/   SpeechEngine protocol; KokoroEngine (sherpa-onnx), Caramel2Engine and VoxCPM2Engine (MLX), PhononEngine (Core ML), PiperEngine (imports),
            Zonos3Engine (not compiled in 1.0); WordGuesser (misaki + BART), GenerationController (runs one engine
            at a time, chunking, queue), AudioExporter (MP3/AAC/ALAC/WAV),
            BackgroundJob, NowPlaying, VoiceRecording + RecordingTranscriber (your own voice)
  Stores/   ModelStore (asset packs: waitForPacks, refreshPacks, downloadPack, delete via AssetPackManager),
            DownloadManager (VoxCPM2/import downloads, SHA-256), ProStore (StoreKit 2), AdsManager (AdMob + UMP +
            ATT), LibraryStore, ImportStore, CustomVoiceStore, ReadingQueue
  Support/  AppConfig (URLs, ad unit ID), AppSettings, StoreDemo (Debug-only screenshot mode), DeviceInfo,
            VoiceCatalog, Theme, SecureStore, Draft, Platform
  Views/    HomeView (Create tab), VoicesView, LibraryView, SettingsView, ProView, ProGem, ImportView,
            MyModelsView, VoicePickerSheet, OnboardingView, AcknowledgementsView, AppTabBar, StarfieldView,
            Components (StarryScreen, ProDiamondButton)
Extensions/AssetDownloader/   StoreDownloaderExtension (shouldDownload = true) + entitlements
Packages/CaramelTTS/  Caramel 2 in Swift (MLX). Also builds on Linux, where it can be tested without a Mac
Packages/TTSCore/   Pure Swift logic with tests: Access (limits), ModelCatalog (models, precisions, asset packs),
                    MisakiG2P, Homographs, KokoroPhrasing, TextChunker, TextNormalizer, SpokenForms, PiperWords, Imports, HubImport,
                    Library (records/index.json), RemoteFiles, AudioMath, DeviceCapability, SizeFormatter
Resources/          sample clips, icons, privacy manifest
StoreKit/           Products.storekit for simulator testing
fastlane/           Fastfile: ios beta lane (match with git storage on the "certificates" branch)
scripts/            see section 6
docs/               APP-REVIEW-NOTES.md (review notes + App Privacy answers in Part B), APP-STORE-LISTING.md,
                    privacy-policy.md, DESIGN.md, PRO-MODELS.md, VOICE-CLONING.md, IMPORTING.md, LAUNCH-DAY.md,
                    DEVICE-TEST-CHECKLIST.md, SETUP-GUIDE.md, TTS-App-Build-Spec.md (original spec, partly
                    outdated: this file wins), store/ (final App Store screenshots + subscription review image)
server/feedback     receives bug reports, suggestions and crash reports: the Worker, its tests and the database tables
tools/importlab     command-line tester for Hugging Face imports
```

## 6. Builds and automation (all on GitHub Actions)

Dispatch workflows with the REST API (GraphQL is blocked here, so `gh workflow run` fails):

```
gh api -X POST repos/starchip942/pocket-narrator/actions/workflows/<file>/dispatches -f ref=main
gh api -X POST repos/starchip942/pocket-narrator/actions/workflows/app-store-setup.yml/dispatches \
  -f ref=main -f 'inputs[script]=setup_listing.py'
```

Wait a few seconds after `git push` before dispatching, or the run may use the old commit. Commit with
`[skip ci]` so pushes don't start the simulator workflow. macOS runners are scarce: "The job was not acquired by
Runner" means dispatch again.

| Workflow | What it does |
|---|---|
| testflight.yml | Builds and uploads the app to TestFlight (fastlane, match `force: true`). Apple processing can take up to about 2 hours. |
| ios.yml | Core tests + simulator build + screenshots (scripts/ci_simulator.sh). |
| asset-packs.yml | Builds the asset packs for Kokoro's FP32 and 8-bit versions with `xcrun ba-package` and uploads them (make_asset_packs.py, upload_asset_packs.py). |
<<<<<<< HEAD
| app-store-setup.yml | Ubuntu, API only. Input `script`: setup_subscriptions.py, setup_listing.py, update_text.py (store text only), upload_screenshots.py, or check_release.py (changes nothing; shows what is still missing). |
| store-shots.yml | Real App Store screenshots on iPhone 17 Pro Max + iPad Pro 13" simulators (scripts/ci_store_shots.sh, launch args `-StoreDemo YES -ScreenshotTab … -ShowPro YES`). Then `scripts/frame_store_shots.py` adds captions locally (Playwright). |
=======
| app-store-setup.yml | Ubuntu, API only. Input `script`: setup_subscriptions.py, setup_listing.py, upload_screenshots.py, or check_release.py (changes nothing; shows what is still missing). |
| store-shots.yml | Real App Store screenshots on iPhone 17 Pro Max + iPad Pro 13" simulators (scripts/ci_store_shots.sh, launch args in StoreDemo.swift), or one of the two with the `device` input. Then `scripts/frame_store_shots.py` adds captions and the device frame locally (Playwright). |
>>>>>>> e8c32d21262f310e7773763fb9c44979f725145e
| crashes.yml | Collects TestFlight crash reports and feedback, App Store reviews and hang reports, and lists builds (scripts/fetch_crashes.py). What people wrote is encrypted, because the repository is public. |

Other scripts: `symbolicate.py` (names the functions in a crash report from the app), `asc.py` (App Store Connect API client, PyJWT ES256), `fix_framework_min_os.sh` (fixes framework
MinimumOSVersion, ITMS-90208), `set_identity.py` (fills
IDs incl. AdMob in one go), `fetch_kokoro.py`, `make_icons.py`, `listing.json` (subtitle, promo text, keywords,
description, review notes).

Local checks without a Mac: `swift test` in `Packages/TTSCore` (Linux Swift 6.4.3 toolchain was used), and
`swiftc -parse` for app files. Real compile errors only show in CI.

### Repo visibility

The repo was public for a while so macOS runners were free (GitHub billing had blocked paid macOS minutes). On
Dec 21 the owner meant to make it **private** again (GitHub still showed it as public that evening: check). Private repos pay for macOS minutes, so the TestFlight, simulator and
store-shots workflows may fail to start until GitHub billing works. If that happens, tell the owner in plain words:
fix billing at github.com/settings/billing, or make the repo public again. The Ubuntu-only workflow
(app-store-setup.yml) still works on free private minutes.

## 7. App Store Connect status (Dec 18)

Done via the API:
- Subscriptions: group, both plans, prices in 175 territories, availability, 1-week free trial, localizations,
  **review screenshot (Pro page) on both: READY_TO_SUBMIT**.
- Listing for version 1.0.0: subtitle "Private, Unlimited Narration" (no "Free": guideline 2.3.7), promotional text, keywords, description, support +
  marketing URL, copyright "2026 ETHEM SAHIN", release after approval, categories Productivity / Utilities,
  privacy URL, content rights (uses third-party content), price free, age rating (26 answers, advertising yes),
  available in all territories except mainland China (owner's choice, Dec 22, 2026: Apple wants an AI filing there).
- **Screenshots:** 4 iPhone 6.9" (1320 x 2868, APP_IPHONE_67) and 4 iPad 13" (2064 x 2752,
  APP_IPAD_PRO_3GEN_129), real app captures with captions: "Paste text. Hear it read." / "54 voices, free." /
  "Every reading is saved." / "Private. No account." Files in docs/store/.
- Asset packs: all three processed.

## 8. What's left before Submit

Owner's part (instructions already given):
1. Tax form (likely W-8BEN) and bank account in App Store Connect → Business (the Paid Apps Agreement was accepted Dec 18, 2026; check that the other two are in).
2. **AdMob:** create an account, an iOS app "Pocket Narrator" (not listed yet), a Rewarded unit "Pro try". Send the
   App ID (contains ~) and the ad unit ID (contains /).
3. **Review contact phone:** they type it in iOS App 1.0.0 → App Review Information → Phone Number → Save.
4. **App Privacy questionnaire** (no API). Answers are in docs/APP-REVIEW-NOTES.md Part B (AdMob: Device ID used
   for tracking, Advertising Data, Product Interaction, Coarse Location, all for third-party advertising).
5. **EU Digital Services Act trader status** (Business → Compliance). They make money from the app, so they
   are most likely a trader; the address, phone and email then appear on EU App Store pages. Address proof can
   be e-Devlet's "Yerleşim Yeri ve Diğer Adres Belgesi" or a utility bill in ETHEM SAHIN's name; a PTT P.O. box
   is allowed with a receipt. The owner asked whether EU can wait: option offered was to remove the 27 EU
   territories now and add them back later. **No answer yet.** Apple may still ask the trader question at submit.
6. **Keep the iPad app off Macs:** App Store Connect → Pricing and Availability → "iPhone and iPad Apps on Apple Silicon
   Mac" → untick "Make this app available" → Save. If a macOS platform was added to the app record, never submit it.

Agent's part:
1. AdMob: done Jan 1, 2027. The app ID is in `project.yml`, the rewarded unit in `App/Support/AppConfig.swift`, and `app-ads.txt` is
   on the HF Space. Debug builds and builds with the Pro test switch show Google's test ads. Consider adding Google's recommended
   SKAdNetwork IDs to project.yml (only cstr6suwn9 is there now).
2. After the phone is entered: re-run `setup_listing.py` so it fills review contact name, email and notes
   (it failed before because the phone is required).
3. Final release build (build 21+), made with the TestFlight workflow's **"Pro test switch" box OFF** (its default; tick it for the owner's own test builds); includes the Settings note fix ("Highest Quality sounds best. Compact uses
   less space and memory."). Attach it to version 1.0.0 via the API, check everything, then the **owner** presses
   Submit for Review (with the subscriptions added to the submission).

## 9. Known gotchas

- `AssetPackManager.assetPackIsAvailableLocally` needs iOS 26.4: use `url(for: FilePath)` + fileExists instead.
- `KokoroEngine.wordGuesserDirectory(models:)` must be `@MainActor`.
- App Store Connect API: set subscription availability before prices (else 409 UNSUPPORTED_TERRITORY); the review
  detail GET can return null data (POST it instead); contactPhone is required with a + country code.
- The StoreDemo hooks are `#if DEBUG` only; release builds ignore them.
- Old mockup screenshots in earlier sessions showed ZONOS3-Mini and "10,000" characters: never use them.
- Private data (draft, queue, custom voices, recordings) lives in Application Support/Private, kept out of backups.
- `PiperFileCheck` must run before sherpa-onnx opens an imported voice: sherpa calls `_Exit` on files it can't use.
- Caramel 2 and VoxCPM2 must not use the GPU in the background (MLX throws where nothing can catch it): see `synthesizePart`.
- `LibraryStore` never deletes audio without a `.making` marker. Don't bring back "remove everything not in the index".
- After an MLX error inside `withError`, arrays are empty and reading one (`asArray`) crashes: call `errors.check()` first
  (see CaramelModel).
- The Pro page counts its voices from VoiceCatalog (51 now). `docs/store/review-pro.png` still says 33: remake it
  (store-shots).
- The owner's memory note about Pocket Narrator may still say an old free limit; the truth is 5,000 per reading.
