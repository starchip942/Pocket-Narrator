# Pro models: status and how to switch them on

> ZONOS3-Mini is not in 1.0: its Swift package is macOS-only and needs an mlx-swift version that conflicts with speech-swift. See project.yml.

Caramel 2, Phonon and VoxCPM2 are **switched on** (pending real device tests).

## ZONOS3-Mini (44.1 kHz)

| | |
|---|---|
| iPhone-ready weights | `HydroLabs/ZONOS3-Mini-swift-q8` (Apache-2.0), ~1.66 GB, **8-bit, no 4-bit** |
| Engine | `github.com/xocialize/mlx-zonos3-tts-swift`, product `Zonos3Core` (MIT, Swift + MLX) |
| App code | `App/Engine/Zonos3Engine.swift` |
| Voices | 25 of the 27 built-in voices. Minjun and Haoran are hidden: they don't read English reliably (same at FP16) |

**How the weights were made** (reproducible): Zyphra's `tools/convert_gguf.py lm lm/zonos3_mini --outtype q8_0`,
then the Swift port's `Tools/convert_gguf.py` (repacks Q8_0 into MLX 8-bit, bit for bit). Decoder and speaker
encoder are Zyphra's files unchanged. Checked with Zyphra's own C++ runtime on the Q8_0 file: all 25 voices read
the sample sentence correctly (speech-to-text check), about 2.5x faster than real time on a 2-core cloud CPU.

**Status**
1. **Upload: done.** All files are on HydroLabs; the app downloads commit `353539df…` (pinned).
2. **iOS support.** The package declares macOS 26 only and uses a fork of mlx-swift. If the iOS build refuses it,
   fork it, add `.iOS(.v18)`, and point `project.yml` at the fork.
3. **RAM.** `ramBytes` is an estimate (3 GB). Measure on an 8 GB iPhone and adjust.
4. **Text normalization.** The Swift port reads text literally (numbers and abbreviations aren't expanded).

## Caramel 2 (48 kHz): the default Pro model

| | |
|---|---|
| Model | `naklecha/caramel-2` @ `c9d3330b…` by Cloudy (cloudy.so), Apache-2.0, 1.1B parameters, distilled from VoxCPM2. 2.39 GB, BF16 only |
| Engine | Our own Swift port of its `caramel.py` (commit `f44268ee`) in `Packages/CaramelTTS`, on the same mlx-swift as speech-swift |
| App code | `App/Engine/Caramel2Engine.swift`; voices, tokenizer and loudness in `TTSCore/CaramelText.swift` (tested) |
| Voices | 2: one female, one male. The model's acted tones were removed on Dec 22, 2026 (owner's choice; see below). No voice cloning, so "Your voices" stay on VoxCPM2 |
| RAM gate | 3.9 GB: an 8 GB device is a tight fit, 6 GB is too little. An estimate until measured on a device |

**Checked against the original** (Dec 21, 2026): same tokens for four test texts, the same length to the sample
(130,560) and the same waveform at the start (0.99+), drifting slowly as rounding differs between a CPU and an L4.

**Settings, measured** on an L4 with the original code: 365 words of prose, transcribed by Whisper large-v3-turbo.

| Part length, takes, steps (female) | Wrong words |
|---|---|
| 120 characters, 4, 16 | 2.2% |
| 200, 4, 16 | 1.4% |
| 200, 1, 16 | 0.8% |
| **300, 4, 16** | **0.5%** |
| 420, 4, 16 | 1.1% |
| 600, 4, 16 | 0.8% |

A small test: differences under about 1% are noise. It shows that short parts and extra takes don't help accuracy, so
the app uses 300 characters and one take. 10 steps read as accurately as 16; whether it sounds as good wasn't tested,
so it stays at 16. If iPhones turn out too slow, that's the first thing to try.

**Bad takes** (Dec 22, 2026). With the original's settings about 1 take in 10 comes out slurred, creaky or with an odd
melody. It's chance: a seed that sounds good on one text says nothing about the next. The original
hides it by making four takes. Two settings fix it at no cost: the starting noise at 0.9 of its strength, and guidance
2.0 throughout instead of 1.25 to 1.8. 6 texts, 2 speakers, 4 takes each, natural tone; "bad" means NISQA-TTS under 3.2 or
UTMOS under 3.3:

| Noise, guidance | Female: naturalness, bad | Male: naturalness, bad | Wrong words (female, male) |
|---|---|---|---|
| 1.0, 1.25 to 1.8 (original) | 4.19 / 4.01, 12% | 3.94 / 3.90, 4% | 0.1%, 5.6% |
| 0.9, 1.25 to 1.8 | 4.25 / 4.14, 4% | 3.76 / 4.16, 4% | 2.0%, 1.8% |
| **0.9, 2.0 (the app)** | 4.29 / 4.31, 0% | 3.92 / 4.28, 0% | 0%, 0% |
| 0.85, 2.0 | 4.27 / 4.34, 0% | 3.80 / 4.28, 4% | 0.8%, 0.1% |

0.8 and below drags and rambles. Some takes never end or crawl, so the app checks the pace and
makes those again. 32 steps instead of 16 didn't help.

**Why there are no tones.** The model can be told to sound happy, excited, thoughtful, serious or loud. Measured over 160
clips, the average pitch, melody, speed and loudness of the five were almost the same, and "shout" wasn't louder.

**Changed from the original:** no Opus round trip in the mastering, simpler scoring of takes, and a part that never
ends is made again. **Speed on iPhone and iPad is unknown** until it's tried on a device; the authors say about real
time on an M3 Pro.

**Testing without a Mac:** the package builds on Linux (needs libopenblas-dev, liblapacke-dev, gfortran). mlx-swift
picks the GPU by default even there, so set the default device to the CPU, and turn `compile` off. It's slow: about 7
minutes for 3 seconds of audio on 2 cores.

## Phonon 31M (24 kHz, 48 kHz after LavaSR): the light Pro model

Added Dec 24, 2026: the owner asked for a light Pro model, smaller than Kokoro (31 against 82 million parameters).

| | |
|---|---|
| Model | `gradium/phonon-31m-en` @ `92741c5b…` by Gradium, Apache-2.0, English only. Don't swap in Phonon 4.5m, 6.8m, 13m or 40m: those are CC BY-NC, not for paid apps |
| Files | Gradium's own Core ML export, `phonon-31m-en-coreml.zip` from the xn-ptts 0.10.1 release, 117 MB, FP16. The app can't unzip, so it downloads the same files one by one from `HydroLabs/phonon-31m-en-coreml` @ `b197f65c…`, an unchanged public copy made with `scripts/publish_phonon.py` |
| Engine | Swift package `gradium-ai/xn-ptts` 0.10.1, product `ptts`, module `PhononTTS` (MIT or Apache-2.0): a prebuilt Rust core on Core ML, mostly on the Neural Engine, not the GPU |
| App code | `App/Engine/PhononEngine.swift` |
| Voices | 41 of the 42 English ones in `gradium/phonon-voices` (Apache-2.0): 15 American, 15 British, 11 characters. Left out: Morwenna of the Deep, a seductive voice. No voice cloning, no speed setting |
| Memory | Gradium says about 95 MB. The gate is an estimate of 500 MB, so every supported device can run it |

- **Why this one:** in Gradium's own listening test it scored 2098 against Kokoro's 2043, and it misread fewer hard sentences (1.5% against 3.5%).
  Supertonic 3 has use restrictions the app would have to pass on to its users.
- **Reading check:** 410 clips (41 voices, 10 takes of the sample sentence, FP32 on a CPU): Whisper small.en heard every word right.
- **First use** prepares the model on the device (about 10 seconds on an iPhone 16 Pro, says Gradium) and keeps that copy, so it
  takes about twice the download in storage.
- **Pauses:** every pass ends with 0.55 to 0.75 seconds of silence. The engine trims it to Kokoro's pauses.
- **Not tested on a device yet.** In the simulator, CI has the app download it and read a sentence. The simulator has no Neural
  Engine, and downloads there without the system's background service, so downloading in the background is untested too.

## VoxCPM2 (48 kHz)

| | |
|---|---|
| Engine | `soniqo/speech-swift`, module `VoxCPM2TTS` (MLX, Apple GPU), same pinned package as Kokoro. iOS 18+, runs on iPhone and iPad |
| 8-bit weights | `aufklarer/VoxCPM2-MLX-int8` @ `471a37b8…`, 2.95 GB (Apache-2.0) |
| FP16 weights | `aufklarer/VoxCPM2-MLX-bf16` @ `6ab24e43…`, only `model.safetensors` (4.96 GB). The repo also has the same weights split in two; downloading both would load them twice |
| App code | `App/Engine/VoxCPM2Engine.swift` (compiled when `VoxCPM2TTS` can be imported) |
| RAM gate | 8-bit 4.3 GB (needs an 8 GB device), FP16 6.2 GB (12 GB device). Estimates until measured |
| Voices | 8 presets (Nora, Clara, Maya, Evelyn, Arthur, Daniel, Leo, Walter). Each was designed once from a text description with the full official model, and is cloned at run time from a bundled reference clip (`Resources/VoiceRefs/voxcpm2_<id>.m4a`, reference audio + the same clip as a prompt with its transcript, fixed seed per voice). That keeps one voice across every chunk |

**Loudness and tone** (Dec 22, 2026). 96 clips (8 voices, 6 texts, official model with the app's settings): every word right,
and no slurred takes like Caramel's. But the raw audio is at -31 to -40 dBFS, where Kokoro and Caramel 2 are around -20, and
Arthur and Daniel have sharp s sounds. The app now brings it to -16 LUFS and turns everything above 3.5 kHz down by 6 dB
(`VoiceMastering`): predicted naturalness 4.00 → 4.26 (NISQA-TTS) and 4.01 → 3.96 (UTMOS) on 32 clips. Evelyn and Walter score
lowest, as rough older voices do.

**Open issues**
1. **FP16 is untested.** The library promotes non-quantized weights to FP32 on Apple GPUs by default because
   half precision "can glitch the diffusion loop". The FP16 option keeps them in half precision to fit in less
   memory. If it glitches on device, mark the FP16 variant `.notYetAvailable` in `ModelCatalog.swift`.
2. **Speed on iPhone is unknown.** On M-series Macs it's about real time. On iPhone it is likely slower, so
   a long text may take a while; test it.
3. **mlx-swift fork.** The project pins `xocialize/mlx-swift` (needed by ZONOS) for the whole app, so VoxCPM2 builds
   against the fork too. Expected to work (the fork is newer than speech-swift's minimum), but the first build tells.
4. **Speed setting** doesn't apply to VoxCPM2 (the model has no speed control).
5. Long reference prompts cost a little time on every chunk (the 9 to 14 second reference is re-encoded per chunk).
   If that's slow, cache the encoded prompt inside the engine.

## Selling Pro before the Pro models are on

`ProView` disables the purchase when no Pro model can run in the build or on the device ("Pro isn't for sale
here"), so nobody can buy something that doesn't work. With both engines off, **Pro can't be bought at all**.
Ship v1 with Kokoro only (free, ads unused), or switch on at least one Pro engine first.

## Sample clips

`Resources/Samples/` holds one clip per voice. Every voice the app shows says: "Hi, it's good to meet you. Give me a story, an
article, or a page of your own, and I'll read it to you." Made with each model's full-precision original and the app's own
mastering (-16 LUFS):

- **Kokoro** (54): the FP32 model with the app's sounds, then LavaSR (`scripts/make_samples.py kokoro`).
- **VoxCPM2** (8): OpenBMB's official model on an L4, cloned from the app's own reference clips, 12 takes per voice.
- **Phonon** (41): the FP32 model (`model.safetensors`) with Gradium's `ptts` 0.10.1 for Python, then LavaSR; 10 takes each.
- **Caramel 2** (2 voices): Cloudy's original code on an L4 with the app's settings, 20 takes each.

Takes with a wrong word (Whisper large-v3-turbo) were dropped. Of the rest, Caramel's own scoring chose; for VoxCPM2 and Phonon the take
Whisper was surest of. The hidden ZONOS3-Mini clips still say the old sentence.
