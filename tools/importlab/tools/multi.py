import sys, sherpa_onnx, soundfile as sf
cfg = sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
    vits=sherpa_onnx.OfflineTtsVitsModelConfig(model="e2e/lessac/en_US-lessac-high.onnx", lexicon="e2e/extra.txt,/home/claude/piper_test/lexicon-en-us.txt", tokens="e2e/lessac/tokens.txt"), num_threads=2))
tts = sherpa_onnx.OfflineTts(cfg)
a = tts.generate("My friend Zendaya posted it yesterday.", sid=0, speed=1.0)
sf.write("e2e/multi.wav", a.samples, a.sample_rate)
