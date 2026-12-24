# Acknowledgements

Shown in the app's Acknowledgements screen (step 7). Keep this list in sync with what ships.

| Component | Used for | License | Source |
|---|---|---|---|
| Kokoro-82M (hexgrad) | Free voice model | Apache-2.0 | https://huggingface.co/hexgrad/Kokoro-82M |
| Kokoro-82M ONNX (sherpa-onnx, csukuangfj) | Kokoro model files: FP32 and 8-bit downloads; the FP16 copy inside the app is made from the FP32 file | Apache-2.0 | https://huggingface.co/csukuangfj/kokoro-multi-lang-v1_0 |
| Kokoro-82M Core ML (aufklarer) | Kokoro's word guesser (dictionaries + small G2P model) only | Apache-2.0 | https://huggingface.co/aufklarer/Kokoro-82M-CoreML |
| LavaSR v2 (Yatharth Sharma) | Adds the high sounds Kokoro and Phonon lack (24 to 48 kHz). Its Python code was ported to Swift in `TTSCore/VoiceUpscaler.swift` (changed: the new part ends at 17.5 kHz and follows the voice's own loudness); weights stored as FP16 | Apache-2.0 | https://github.com/ysharma3501/LavaSR |
| CMU Pronouncing Dictionary (Carnegie Mellon University) | Sounds for 29,000 names and words, converted to Kokoro's symbols (`Resources/Words/extra_words.json`) | BSD-2-Clause, Copyright (C) 1993-2015 Carnegie Mellon University | https://github.com/cmusphinx/cmudict |
| wordfreq (Robyn Speer) | Picked which words to include; not shipped | Apache-2.0 | https://github.com/rspeer/wordfreq |
| speech-swift (soniqo) | Kokoro's phonemizer; VoxCPM2 engine | Apache-2.0 | https://github.com/soniqo/speech-swift |
| swift-transformers (Hugging Face) | Model download helper (via speech-swift) | Apache-2.0 | https://github.com/huggingface/swift-transformers |
| ZONOS3-Mini (Zyphra) | Pro voice model (step 6) | Apache-2.0 | https://huggingface.co/Zyphra/ZONOS3-Mini |
| Caramel-2 (Cloudy, https://cloudy.so) | Best Pro voice model. Copyright 2026 Cloudy Softwares Inc.; distilled from VoxCPM2. Its Python code was ported to Swift in `Packages/CaramelTTS` (changed: no Opus pass, faster candidate scoring). LICENSE and NOTICE are kept there and download with the weights | Apache-2.0 | https://huggingface.co/naklecha/caramel-2 |
| Phonon 31M and its voices (Gradium) | Light Pro voice model, unchanged Core ML files. Builds on Pocket TTS and Mimi by Kyutai | Apache-2.0 | https://huggingface.co/gradium/phonon-31m-en |
| xn-ptts (Gradium) | Runs Phonon | MIT or Apache-2.0 | https://github.com/gradium-ai/xn-ptts |
| VoxCPM2 (OpenBMB) | Pro voice model (step 6) | Apache-2.0 | https://huggingface.co/openbmb/VoxCPM2 |
| mlx-zonos3-tts-swift (Xocialize) | ZONOS3-Mini engine | MIT | https://github.com/xocialize/mlx-zonos3-tts-swift |
| VoxCPM2 MLX conversion (aufklarer) | VoxCPM2 weights, 8-bit and FP16 | Apache-2.0 | https://huggingface.co/aufklarer/VoxCPM2-MLX-int8 |
| MLX Swift (Apple, ml-explore) | Runs Caramel 2 and VoxCPM2 | MIT | https://github.com/ml-explore/mlx-swift |
| sherpa-onnx (k2-fsa) | Runs Kokoro and imported Piper voices | Apache-2.0 | https://github.com/k2-fsa/sherpa-onnx |
| ONNX Runtime (Microsoft, via sherpa-onnx) | Runs Kokoro and imported Piper voices | MIT | https://github.com/microsoft/onnxruntime |
| Piper voices (Rhasspy) | Not shipped; users import them. Each voice has its own licence (see its MODEL_CARD) | varies | https://huggingface.co/rhasspy/piper-voices |
| English lexicon (sherpa-onnx tts-models) | Downloaded on first Piper import, not shipped | see note | https://github.com/k2-fsa/sherpa-onnx/releases/tag/tts-models |
| Google Mobile Ads SDK + UMP | Optional rewarded ads | Google terms | https://developers.google.com/admob/ios |

**Lexicon note:** its header says it was built from CMUDict and an English word list ("en_list"). CMUDict is BSD-style;
espeak-ng's `en_list` is GPL-3.0. The app does not ship the file, it downloads it from sherpa-onnx when a user imports
a Piper voice. If you want to ship it in the app or host it yourself, check its licence first.

Apache-2.0 requires shipping the license text and any NOTICE files with the app. The model card (`README.md`)
is bundled next to the Kokoro files by `scripts/fetch_kokoro.py`.

## LAME (MP3 export)

| LAME | MP3 export | LGPL-2.0 | https://lame.sourceforge.io |
|---|---|---|---|
| LAME.xcframework (BB9z) | Prebuilt LAME for Apple platforms, version 3.100.3 | LGPL-2.0 | https://github.com/BB9z/LAME-xcframework |

LGPL notes: LAME is used unmodified and linked as a separate dynamic framework (`LAME.framework` inside the app),
not compiled into the app's own code. Its licence text and a link to its source are shown in the app's
Acknowledgements. Keep it that way: don't switch to a static build of LAME.

