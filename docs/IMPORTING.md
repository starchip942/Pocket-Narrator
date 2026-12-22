# Importing models and making voices (Pro)

> ZONOS3-Mini is not in 1.0: its Swift package is macOS-only and needs an mlx-swift version that conflicts with speech-swift. See project.yml.

## Is there one "iPhone format" for TTS models?

No. A `.safetensors` file only stores a model's numbers. To run them, the app also needs code that knows the model's
design (its architecture), and App Review (guideline 2.5.2) doesn't allow downloading code. Each on-device runtime
has its own format:

| Format | Runtime on iPhone | Can users import it here? |
|---|---|---|
| Core ML (`.mlpackage`, `.mlmodelc`) | Apple Core ML | No. The app would still need model-specific code around it (text to sounds, voices). |
| MLX `.safetensors` + config | MLX Swift, one Swift class per architecture | **ZONOS3-Mini only** (the one architecture the app has code for) |
| ONNX (`.onnx`) | onnxruntime / sherpa-onnx | **Piper voices** (VITS), run by sherpa-onnx |
| GGUF (`.gguf`) | llama.cpp / ggml | No (used by text LLM apps) |
| PyTorch (`.pth`, `.pt`, `.ckpt`, `.bin`) | none | No. Must be converted on a computer first. |

So "import any model" isn't possible on iOS. The app imports the families it can run, and tells the user in plain
words when a file is something else (`ImportInspector` in TTSCore).

## What Pro users can import

**1. English Piper voices** (hundreds of free voices: huggingface.co/rhasspy/piper-voices/tree/main/en)
- Files: `<voice>.onnx` + `<voice>.onnx.json`, from Files or a Hugging Face link to the voice's folder.
- Already-converted sherpa-onnx voices (`vits-piper-*` folders with `tokens.txt`) also work.
- Converted **on the device**, no Python (`PiperConversion`): writes `tokens.txt` from the JSON and appends the
  metadata sherpa-onnx needs to the end of the `.onnx` file (a protobuf message plus more fields parses as one).
- sherpa-onnx 2.x dropped espeak-ng (GPL), so text becomes sounds through an English lexicon, downloaded once
  (6 MB, see the licence note in ACKNOWLEDGEMENTS.md). Newer Piper voices (piper 1.5+) treat sound pairs like "aɪ"
  as one unit; sherpa-onnx reads one character per unit, so those pairs get stand-in characters in `tokens.txt` and
  in a copy of the lexicon for that voice.
- Tested here: Amy (US) reads the test sentence correctly through this exact Swift code + sherpa-onnx 2.0.4.
  British voices use the American lexicon, so a few words come out with US pronunciation (shown in the app).
- Runtime: Swift package `https://github.com/k2-fsa/sherpa-onnx` 2.0.4, product `sherpa-onnx` (Apache-2.0, ships
  prebuilt static xcframeworks and onnxruntime). Engine: `App/Engine/PiperEngine.swift`.

**2. ZONOS3-Mini checkpoints** in the Swift layout (`config.json` with `"format": "zonos3-mlx-swift/1"`,
`lm/`, `codec/`, `tokenizer.json`, optional `speaker_encoder/` and `voices.json`). For example fine-tunes, converted
the same way as our own build (Zyphra's `tools/convert_gguf.py` + the port's `Tools/convert_gguf.py`). Run by the
existing `Zonos3Engine`. Test link: `huggingface.co/HydroLabs/ZONOS3-Mini-swift-q8`.

**Limits:** English only; one voice per import; at most 3.5 GB and at most half the device's memory.

## What happens when someone pastes a link

Shared code in TTSCore (`HubImporter`, `ImportInspector.firstStep`), so the app and the test tool run the same steps:

1. **Look up the files** (names, sizes, hashes) with one request. Nothing is downloaded yet.
2. **First look, names only.** A folder with many voices (even the whole `rhasspy/piper-voices` repo) becomes a
   list of English voices to pick from. The same voice in several qualities counts once (highest quality, full
   precision). Links to Kokoro, VoxCPM2 or ZONOS repos say the model is already in the app.
   Voices whose names don't say they're English are checked first (step 3), so the list only has voices that work.
3. **Check that it can run, before downloading it.** Read the settings files (`.onnx.json` / `config.json`), then only
   the first 4 KB and last 64 KB of the `.onnx` file: its inputs and metadata are there. It has to be a Piper model, in
   English, with the sounds English needs. Other `.onnx` + `tokens.txt` repos (speech recognition, other TTS) stop here.
   Models with no engine in this build (ZONOS3-Mini in 1.0) are refused here too. `PiperFileCheck` checks the whole
   file again after the download.
4. **Download** with progress, checking each file's SHA-256 when Hugging Face publishes one.
5. **Convert** (Piper), then **read a test sentence**, unheard (`VoiceTrial`). A voice that only makes noise or silence
   isn't added: some have all the right files and still don't work (rocky232/piper-sarah-atlas), and only this shows it.
6. **Select it**, so the next reading uses it.

Problems get plain messages: typo or private (401/404), gated models (terms to accept), Hugging Face busy
(429/5xx, retried once), offline, other languages, formats phones can't run, already added.

## Words the voice doesn't know

sherpa-onnx skips any word missing from the voice's word list (names, brands, new words). Before each reading,
`PiperEngine.prepareText`:
1. respells with known words: "TikTok" → "Tik Tok", "MrBeast" → "Mr Beast", "GPU" → "G P U";
2. asks Kokoro's word guesser (`WordGuesser`: Kokoro's dictionaries + its 1.5 MB neural G2P, already bundled) for
   the rest, converts Kokoro's symbols to Piper's (`PiperWords.lexiconPhones`), appends them to the voice's word
   list and reloads the voice once.

Test: "My friend Zendaya posted a TikTok about Kubernetes and MrBeast..." went from "My friend posted a about and"
to the full sentence (Lessac high and Amy medium, checked with Whisper).

## Testing imports without a phone

`tools/importlab` runs the real TTSCore import steps against live links:
`swift run importlab <link> [voice name] [--download <dir>]`, and `importlab words ...` for the word fixes.
On Dec 22, 2026 it was run on 1,415 repos (the most downloaded TTS, Piper, VITS and sherpa-onnx ones): 69 that couldn't
work used to be accepted and are now refused before the download. The voices it accepts were downloaded and spoken with
sherpa-onnx 2.0.4 too. Before that, tested on 26 real repos (Piper voices and folders, sherpa-onnx conversions, Kitten, Kokoro, VoxCPM2, ZONOS,
Chatterbox, XTTS, F5, CSM, Dia, NeuTTS, Orpheus, VibeVoice, typos), and 8 Piper voices downloaded, converted,
spoken with sherpa-onnx 2.0.4 and checked with Whisper.

## Your own voice (voice cloning)

- Your Voices > New voice from a recording: the user reads a short script aloud (Record, then Stop; 20–30 s
  recommended, at least 10, stops itself at 30), and can listen back.
- Kept on the device: the first 30 s (Application Support/VoiceRecordings/<id>.wav), its words (Apple's on-device
  speech recognition) and, when ZONOS3-Mini is downloaded, its 192-number voice print (`CustomVoices.json`).
- VoxCPM2 speaks from the recording plus its words (closest copy); ZONOS3-Mini from the voice print (made from the
  recording later if ZONOS wasn't downloaded yet). New voices go to VoxCPM2 where it fits in memory.
- Why: tested with 4 real speakers, see docs/VOICE-CLONING.md.

## Where things live

| What | Where |
|---|---|
| Imported models | Application Support/Imported/<id>/ + `manifest.json` (excluded from backup) |
| Piper lexicon | Application Support/Imported/lexicon-en-us.txt |
| Your voices | Application Support/CustomVoices.json + VoiceRecordings/ (backed up; about 2.6 MB per voice) |

## Still to test on a real device

1. Build with sherpa-onnx in Xcode (CI). If the package's binary download fails, pin another 2.0.x tag.
2. Import Amy from the link in APP-REVIEW-NOTES.md and read a long text with names in it (checks the word guesser
   loads from the bundled Kokoro folder on the device).
3. Make a voice from a 20-second recording and compare it with the speaker.
4. Import the HydroLabs ZONOS folder from its link and check it loads like the built-in one.
