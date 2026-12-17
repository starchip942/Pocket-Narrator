
## Kokoro engine (changed Dec 17, 2026)

Kokoro no longer uses the Core ML build (aufklarer/Kokoro-82M-CoreML's `kokoro_5s`). That build only takes 5 seconds
of speech per pass, so every reading was cut into tiny pieces and sounded choppy next to Kokoro in a browser.

Now:
- Model: the full Kokoro v1.0 ONNX model (csukuangfj/kokoro-multi-lang-v1_0, sherpa-onnx's export), run by sherpa-onnx
  on the CPU, one pass per part of a reading (up to 510 sounds). Each version is an Apple-hosted asset pack
  (Background Assets, so the minimum is iOS 26 / macOS 26): KokoroFP32 installs with the app and is the default,
  KokoroFP16 and KokoroINT8 download when chosen, and any of them can be deleted in Settings > Downloaded Models.
  Packs are built and uploaded by the "Asset packs" workflow (scripts/make_asset_packs.py, upload_asset_packs.py);
  run it again only when a model file changes. Voices, tokens and the word guesser stay bundled (BundledModels/Kokoro).
  The downloader extension (Extensions/AssetDownloader, bundle ID com.metesahin.pocketnarrator.AssetDownloader)
  shares the App Group group.com.metesahin.pocketnarrator with the app.
- Reading the text: `TTSCore/MisakiG2P.swift`, a port of misaki (Kokoro's own G2P): its dictionaries, the small-word
  rules ("the apple" = ði, "the box" = ðə; to, a, an, I, in), endings, capitals and stress. Word classes come from
  Apple's NLTagger. Words the dictionaries can't build go to speech-swift's small neural guesser. Matches misaki on
  39 of 40 test sentences with the same word classes. The sounds go to sherpa-onnx directly (`phonemeCodepoints`).
- No GPU or Neural Engine, so the iPadOS 27 Metal crash can't happen in Kokoro any more.
- The Swift Playgrounds copy is retired (sherpa-onnx is a binary package).
