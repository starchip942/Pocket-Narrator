import sys, sherpa_onnx, soundfile as sf
m = "e2e/lessac/en_US-lessac-high.onnx"
cfg = sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
    vits=sherpa_onnx.OfflineTtsVitsModelConfig(model=m, lexicon="/home/claude/piper_test/lexicon-en-us.txt", tokens="e2e/lessac/tokens.txt"), num_threads=2))
tts = sherpa_onnx.OfflineTts(cfg)
a = tts.generate(sys.argv[1], sid=0, speed=1.0)
sf.write(sys.argv[2], a.samples, a.sample_rate)
