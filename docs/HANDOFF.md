
## Kokoro engine (changed Dec 17, 2026)

Kokoro no longer uses the Core ML build (aufklarer/Kokoro-82M-CoreML's `kokoro_5s`). That build only takes 5 seconds
of speech per pass, so every reading was cut into tiny pieces and sounded choppy next to Kokoro in a browser.

Now:
- Model: the full Kokoro v1.0 ONNX model in FP32 (csukuangfj/kokoro-multi-lang-v1_0, sherpa-onnx's export), bundled and
  the default on every device. Run by sherpa-onnx on the CPU, one pass per part of a reading (up to 510 sounds).
  8-bit is an optional download. There is no Kokoro FP16 any more.
- Reading the text: `TTSCore/MisakiG2P.swift`, a port of misaki (Kokoro's own G2P): its dictionaries, the small-word
  rules ("the apple" = ði, "the box" = ðə; to, a, an, I, in), endings, capitals and stress. Word classes come from
  Apple's NLTagger. Words the dictionaries can't build go to speech-swift's small neural guesser. Matches misaki on
  39 of 40 test sentences with the same word classes. The sounds go to sherpa-onnx directly (`phonemeCodepoints`).
- No GPU or Neural Engine, so the iPadOS 27 Metal crash can't happen in Kokoro any more.
- The Swift Playgrounds copy is retired (sherpa-onnx is a binary package).
