# Offline AI Voices — iOS App Build Spec (Phase 1)

> Brief for the coding agent building this app. Read all of it before writing code.
> The owner is **not technical**: explain choices in plain language, ask only when truly blocked,
> and **do not start building until the owner says so**.

---

## 1. What we're building

An English-only text-to-speech app for iPhone and iPad. **All speech is generated on the user's device.**
No servers, no accounts, no internet needed after a model is downloaded.

Selling points (use them in the store listing and onboarding):
- **Free to start.** Kokoro is free. Pro is $4.99 a month after a 7-day free trial.
- **Works offline.**
- **Private.** Text never leaves the device.

Phase 1 is local-only. No cloud voices, no API (those are later phases, see §13). iPhone and iPad only: no Mac app.

---

## 2. Models (Phase 1: exactly 3)

| Tier | Model | License | Output | Price | Devices |
|---|---|---|---|---|---|
| **Free** | Kokoro-82M (`hexgrad/Kokoro-82M`) | Apache-2.0 | 24 kHz | Free | **Must support iPhone 11 and later** |
| **Paid** | ZONOS3-Mini (`Zyphra/ZONOS3-Mini`) | Apache-2.0 (weights) | 44.1 kHz | **Pro unlock** | Mid-range and newer (gate by RAM, see §4) |
| **Paid** | VoxCPM2 (`openbmb/VoxCPM2`, ~2B) | Apache-2.0 | 48 kHz | **Pro unlock** | Devices with 8 GB of memory or more (8-bit), 12 GB (FP16). **No FP32 option** (too large) |

Removed and not to be added: LuxTTS (owner rejected quality), Phonon, Pocket TTS, Higgs TTS 3, any model with a
non-commercial or prohibited-use license.

Before shipping, re-check each model's license file and keep an **Acknowledgements** screen that lists every model,
its license and its authors.

### Known starting points for on-device versions (verify before use)
- Kokoro Core ML: `mlboydaisuke/Kokoro-82M-CoreML` (Apache-2.0, split into 4 packages, load them **one at a time**:
  two big Core ML models in memory at once runs out of RAM on iPhone), `kamilobad/Kokoro-82M-CoreML` (FP32/INT8),
  the `soniqo/speech-swift` SDK. A non-palettized FP16 build is reported working on iOS 18 down to the A14.
  **Test it on a real iPhone 11 (A13).**
- ZONOS3-Mini: `mlx-community/ZONOS3-Mini-swift-ptq` (MLX Swift). The official repo `github.com/Zyphra/ZONOS3-Mini`
  has `tools/convert_gguf.py` and PyTorch weights for producing other precisions. 27 built-in voices, 10 English
  (Wyatt, Savannah, Rupert, Imogen, Cillian, Jett, Thaddeus, Willow, Morgana, Sakura).
- VoxCPM2: `aufklarer/VoxCPM2-MLX-int8` and `-bf16` (MLX, run by soniqo/speech-swift's VoxCPM2TTS on iPhone and iPad, Apache-2.0).

---

## 3. Precision setting: FP32 / FP16 / FP8

The user picks the model precision in Settings, **per model**. **FP16 is the default.**

| Option | UI label | What it means | Notes |
|---|---|---|---|
| FP32 | "Maximum (FP32)" | Full precision | Biggest download and RAM use, slowest; the Neural Engine is FP16-only, so FP32 runs on CPU/GPU |
| **FP16** | **"Standard (FP16) — Recommended"** | Half precision | **Default.** In our tests it was audibly the same as FP32 (spectrum match 99.7–99.9% on Kokoro) |
| FP8 | "Compact (8-bit)" | 8-bit weights | Apple hardware has no true FP8 compute. Implement it as **8-bit weight quantization** (Core ML linear int8 or 8-bit palettization, MLX 8-bit) and say so in the info text |

Rules:
- Each precision is a **separate download**. Downloading one doesn't download the others.
- **VoxCPM2 offers only FP16 and 8-bit.** It has no FP32 option anywhere in the UI.
- Only show the precisions the device can actually run. Grey out the rest with a short reason
  ("Needs more memory than this device has").
- Switching precision → offer to delete the old files to free space.
- Never ship a 4-bit option. The owner specifically doesn't want a "compressed" sound.

**Always display sizes.** Show the real numbers (read from the hosted manifest, not hard-coded) in all of these places:
- every precision option: **download size** and **RAM needed**
- every model card in Voices & Models: download size of the selected precision
- every download prompt: size, plus free space left on the device after the download (required by Apple, see §17)
- My Models: **storage used** per model/precision and in total, plus the sample-clip storage

Rough sizes (confirm after conversion):

| Model | FP32 | FP16 | 8-bit |
|---|---|---|---|
| Kokoro | ~325 MB | ~177 MB | ~90 MB |
| ZONOS3-Mini (800M total params) | ~3.2 GB | ~1.6 GB | ~0.8 GB |
| VoxCPM2 (~2.3B) | **not offered** | ~4.6 GB | ~2.3 GB |

---

## 4. Device support and safety checks

- Minimum iOS: **26.0** (Kokoro comes in Apple-hosted asset packs, which need iOS 26; iPhone 11 runs iOS 26/27, so it's covered).
- Kokoro must work on **iPhone 11 (A13, 4 GB RAM)** at FP16.
- Before loading a model: check available memory (`os_proc_available_memory()`), free storage and
  `ProcessInfo.thermalState`. Pick or block the precision accordingly.
- On a memory warning: unload, shrink the chunk size, retry the chunk. **Never crash.**
- Run a one-time **speed benchmark** per model and precision on the device. Use it for time estimates
  ("About 12 min for this text").
- Gate the paid models by measured capability, not by a hard-coded device list. Don't sell a model the device
  can't run: block the purchase button and explain why.

---

## 5. Long text: the chunking engine (core feature)

The model never sees the whole text. Text length must never cause a crash.

1. Normalize the text (numbers, dates, abbreviations).
2. Split at **sentence/paragraph boundaries** into chunks that fit each model's per-pass limit
   (Kokoro ≈ 500 phoneme tokens per pass). Never split mid-sentence.
3. Generate one chunk → append the audio to a file on disk → free the memory → next chunk. RAM stays flat.
4. **Stream playback:** start playing after the first chunk (target < 2 s), and keep generating ahead.
5. Lock the voice settings and seed per job so every chunk sounds the same. For models that accept context
   (VoxCPM2), feed in the tail of the previous chunk for smoother flow.
6. **Peak-normalize each chunk** (cap at about 0.9 / -1 dBFS). In testing, Kokoro's Adam voice hit max volume and
   clipped without this.
7. Import huge files lazily (read in pieces) and cap the import size sensibly.
8. Jobs survive the app being closed: save progress and resume. Keep generating while audio plays in the background
   (background audio mode). Offer "Only while charging" for very long jobs.

---

## 6. Audio quality rules

- Keep each model's **native sample rate** (24 / 44.1 / 48 kHz). Never downsample.
- Internal format: lossless (WAV/CAF PCM 16-bit or float).
- Export options: **AAC 192 kbps (default)**, **ALAC/WAV lossless**. Never export below 128 kbps.
- Voice cloning (if added later) copies the quality of the reference clip, including its muffled highs.
  In testing, clones made from Kokoro clips came out band-limited. Always use clean, full-bandwidth human
  recordings as references.

---

## 7. Monetization

- **Kokoro:** free, all its voices.
- **One subscription: "Pro", $4.99 per month** (Apple price tier $4.99). A single **auto-renewable subscription** in the subscription group "Pro" (product ID `<bundle id>.pro.monthly`),
  that unlocks **both** ZONOS3-Mini and VoxCPM2 (on devices that can run them) for as long as the subscription is active. StoreKit 2.
- **Free trial.** New subscribers get a 7-day free trial (Apple introductory offer, new subscribers only). After the trial, the subscription renews monthly until the user cancels.
- **Renewal and cancellation.** To cancel, the user turns off auto-renew in Settings at least 24 hours before the current period ends. When the subscription lapses, downloaded models stay on the device but lock again. The Pro page shows the price, trial, renewal terms, Terms of Use link (Apple standard EULA), Privacy Policy link, Restore Purchases and Manage Subscription.
- **Text length:** without Pro, Kokoro reads up to **5,000 characters** at a time. Pro removes the limit for every
  model, via the chunking engine in §5. Ad trials on Pro models are capped at 500 characters.
  Without Pro, one rewarded ad also lets Kokoro read one text over the limit.
- The Pro screen shows **which Pro models this device can run** (e.g. "On this iPhone: ZONOS3-Mini. VoxCPM2 needs a
  newer device."). If the device can run neither, the Subscribe to Pro button is disabled with the reason.
- **Restore Purchases** button (required by Apple).
- Enroll in the **App Store Small Business Program** (15% commission).

### Try-before-you-buy flow (decided)

1. **Pre-made sample clips.** Every paid voice has short, pre-generated clips (made with the real model, AAC 192 kbps,
   about 10 s each). They're **bundled in the app** and stay on the device. They play instantly from the model's
   card, with no download and no ad. They must be genuine outputs of that model (Apple rejects misleading samples).
2. **Optional real test.** The user can download a paid model (size shown first, §3) and unlock **1 free generation
   (max 500 characters) by watching a rewarded ad** (Google AdMob rewarded video). Each further try needs another ad.
3. **Installed ≠ usable.** A downloaded but unpurchased paid model stays **locked**. The engine refuses to run it
   unless (a) the user has an active Pro subscription (StoreKit 2 entitlement check, verified transactions only) or (b) an unused ad credit
   exists. Never trust a local flag alone: check the entitlement each time the model loads.
4. A locked model shows a lock badge, "Included in Pro: $4.99 a month", a **Subscribe to Pro** button and a **Delete** button in My Models.
5. After subscribing, the same downloaded files unlock right away. No re-download.

Ad rules:
- App Tracking Transparency prompt before personalized ads; non-personalized ads if the user declines.
- Pause TTS playback while an ad plays. No ads anywhere else in Phase 1 (no banners, no pop-up ads).
- Ad credits are stored locally and only for that model.

### Entitlement check
- Unlock Pro only from StoreKit 2 `Transaction.currentEntitlements` (verified transactions). Check it on launch and
  before every Pro model load. Refunded or expired subscriptions drop out of this list automatically, so no extra refund logic is
  needed in Phase 1.

---

## 8. Model downloads

- **Kokoro FP16 (~177 MB) is bundled inside the app**, so the app works on first launch with no download
  (Apple guideline 4.2.3, see §17). Kokoro FP32 and 8-bit are optional downloads.
- ZONOS3-Mini and VoxCPM2 are **downloaded only when the user chooses**, after a prompt that shows the size.
- Hosting, two options (pick with the owner):
  - **Apple-Hosted Background Assets / asset packs** (Apple hosts the files, no server bill; check the current size
    limits and minimum iOS version), or
  - **Cloudflare R2** (cheap, no download fees) with a JSON manifest: model, precision, size, SHA-256, URL.
- Verify the SHA-256 after every download. Resumable background `URLSession`, Wi-Fi-only toggle, free-space check
  before starting.
- Model files must be pure data (weights). Never download executable code (Apple guideline 2.5.2).

### My Models screen
- Lists every installed model and precision: name, precision, **size on disk**, status (Free / Owned / **Locked** /
  Trial credits left), and a **Delete** button.
- Shows the total storage used by models plus sample clips, and the free space left on the device.
- The bundled Kokoro FP16 can't be deleted (it's part of the app). Extra Kokoro precisions can be.
- Deleting a model does not end the subscription. The user can re-download it any time for free.

---

## 9. Design: clean starry black

See **docs/DESIGN.md** (tokens, writing rules, screen structure) and `docs/design/ui-preview.png`.
In short: black sky with still stars that twinkle only while audio plays, one warm accent (#F2CC85),
standard iOS components, no gradients/glows/indigo, plain specific copy.

---

## 10. Screens (Phase 1)

1. **Onboarding** (2–3 cards): offline, private, optional Pro subscription with a 7-day free trial. Kokoro is ready right away (bundled).
2. **Home / Speak:** text input (paste, type, import .txt/.pdf/.epub if feasible), voice picker, speed slider,
   generate/play, export/share.
3. **Voices & Models:** the 3 models, their voices, bundled sample clips, sizes, and Subscribe to Pro / Download / Try-with-ad
   buttons.
4. **My Models:** installed models, sizes, lock status, delete (§8).
5. **Library:** past generations, re-play, export, delete.
6. **Settings:** precision per model (FP32 / **FP16** / 8-bit; VoxCPM2: FP16 / 8-bit), with sizes; export format;
   Wi-Fi-only downloads; only-while-charging; Restore Purchases; Acknowledgements/licenses; privacy policy.

---

## 11. Tech stack

- Swift + SwiftUI, iOS 18+, iPhone and iPad.
- Inference: Core ML (Neural Engine/GPU) where possible, MLX Swift where that's the available port.
  Keep each model behind one `TTSEngine` protocol (`load(precision:)`, `synthesize(chunk:voice:) -> PCM`,
  `unload()`, `maxChunkSize`, `sampleRate`) so models can be added or swapped later.
- Audio: AVAudioEngine for streaming playback, AVAudioFile for writing, AVAssetWriter for AAC export.
- Payments: StoreKit 2. Ads: Google Mobile Ads SDK (rewarded).
- No analytics SDKs beyond what ads require. Privacy label must be accurate.

---

## 12. Build & release (the owner has **no Mac**)

- Code on GitHub. **GitHub Actions macOS runner** builds the app.
- **fastlane** + App Store Connect API key for signing (`match`) and uploading. No Mac needed.
- Builds go to **TestFlight**. The owner tests on an **M5 iPad Pro**. Kokoro also needs a test on a real
  **iPhone 11** (a friend's phone via TestFlight, or a cloud device farm).
- Private repo: macOS minutes burn 10x faster on the free GitHub plan. Keep CI lean (build only on demand or on
  the main branch).
- Before App Review: Restore Purchases works, models download reliably, nothing crashes on older devices,
  privacy policy URL is live, and in-app purchases are tested in the sandbox.

---

## 13. Later phases (don't build now)

- Apple **Shortcuts / App Intents**: "Speak text with <voice> → audio file".
- **Cloud voices** with pay-as-you-go credits (consumable IAP, ~2.5–3x markup over API cost, credits must not
  expire). Provider shortlist: Qwen-Audio-3.0-TTS or hosted Apache-2.0 models. Skip ElevenLabs unless they approve
  reselling in writing.
- Voice cloning for ZONOS3-Mini / VoxCPM2.

---

## 14. Test findings so far (from cloud CPU tests, 2 cores, no GPU)

| Model | Result |
|---|---|
| Kokoro FP16 vs FP32 | Nearly identical (99.7–99.9% spectrum match). FP16 is the right default. Kokoro tops out at 12 kHz (24 kHz output), which is the slight "compressed" sound, not the precision |
| ZONOS3-Mini (FP32) | ~1x real time on 2 CPU cores, 44.1 kHz, correct transcription |
| VoxCPM2 (bf16) | ~8x slower than real time on CPU, needed >7 GB RAM to load: top-device-only |
| LuxTTS | Rejected by owner |

---

## 15. Open decisions to confirm with the owner

1. App name.
2. Model hosting: Apple-hosted asset packs or Cloudflare R2 (§8).
3. Which Kokoro voices to include (default: `am_adam`; others include `af_heart`, `am_michael`, …).

---

## 16. Accounts & connections (owner + agent)

The agent writes all the code. Only the owner can create accounts, sign agreements and enter bank/tax details.
Walk the owner through each step in plain language when you reach it.

| What | Owner does (once) | Agent does |
|---|---|---|
| **Apple Developer Program** | Enroll ($99/yr), accept agreements | — |
| **Payments (StoreKit 2)** | App Store Connect → Business: sign the **Paid Apps agreement**, add bank + tax info, enroll in the **Small Business Program** | Creates the app record and the single "Pro" auto-renewable subscription ($4.99 per month, 7-day free trial for new subscribers) (via the App Store Connect API key the owner generates), writes all purchase/restore/entitlement code, sandbox testing |
| **Ads (AdMob)** | Create a free Google AdMob account, add payment info, create the app + 1 rewarded ad unit, send the IDs to the agent | Integrates the SDK, ATT prompt, consent form, `app-ads.txt`, privacy label/manifest entries |
| **Model hosting** | Create a Cloudflare account (if R2 is picked) or nothing (if Apple-hosted) | Converts models, uploads files, writes the manifest + checksums, writes the download manager |
| **Builds (GitHub Actions + fastlane)** | Create a GitHub repo, generate an App Store Connect API key and add it as repo secrets (agent gives exact steps) | Writes the CI workflow, signing, TestFlight uploads |
| **Privacy policy page** | Approve the text | Writes it and hosts it (e.g. GitHub Pages) |

Never put secrets (API keys, the ASC key file) in the code or the repo. Use GitHub Actions secrets.

---

## 17. App Review checklist (must pass)

- **4.2.3 Minimum functionality:** the app must work at launch without downloading anything. Kokoro is bundled.
  Every extra download shows its size and asks first.
- **3.1.1 In-App Purchase:** paid models are unlocked only through Apple IAP. There's a working **Restore
  Purchases** button. No links or mentions of other ways to pay.
- **2.3 Accurate metadata:** sample clips and screenshots must come from the real models. Say clearly which voices are
  free and which are paid. The description should say large paid models need a newer device.
- **2.5.2:** downloaded files are model weights only, never code.
- **Don't sell what can't run:** block buying models that aren't supported on the device (§4).
- **5.1 Privacy:** ATT prompt for ads, an accurate privacy label (AdMob collects data; the app itself collects
  nothing), a privacy manifest including the AdMob SDK's, and a privacy policy URL.
- **Review notes:** tell the reviewer that Kokoro works offline at once, that paid models are optional downloads
  (sizes shown), and how to test the subscription and the ad trial.
- Test on the oldest supported device (iPhone 11) before submitting. A crash there is the most likely rejection.
