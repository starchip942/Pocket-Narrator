
## Kokoro engine (changed Dec 17, 2026)

Kokoro no longer uses the Core ML build (aufklarer/Kokoro-82M-CoreML's `kokoro_5s`). That build only takes 5 seconds
of speech per pass, so every reading was cut into tiny pieces and sounded choppy next to Kokoro in a browser.

Now: the full Kokoro v1.0 ONNX model (csukuangfj/kokoro-multi-lang-v1_0, sherpa-onnx's export) runs through sherpa-onnx
on the CPU, one pass per part of the reading (up to 510 sounds). Words become Kokoro sounds with speech-swift's
phonemizer (misaki dictionaries + small G2P model, still from the aufklarer repo), passed to sherpa-onnx directly
(`phonemeCodepoints`), so no word is skipped. `scripts/fetch_kokoro.py` stores the weights as FP16 (163 MB) that run
as FP32. FP32 and 8-bit are downloads from csukuangfj's repos. No GPU or Neural Engine is used, so the iPadOS 27
Metal crash can't happen in Kokoro any more. The Swift Playgrounds copy is retired (sherpa-onnx is a binary package).
