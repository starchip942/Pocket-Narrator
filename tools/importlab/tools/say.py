import sys, sherpa_onnx, soundfile as sf
model, tokens, lex, text, out = sys.argv[1:6]
tts = sherpa_onnx.OfflineTts(sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
    vits=sherpa_onnx.OfflineTtsVitsModelConfig(model=model, lexicon=lex, tokens=tokens), num_threads=2)))
a = tts.generate(text, sid=0, speed=1.0); sf.write(out, a.samples, a.sample_rate)
