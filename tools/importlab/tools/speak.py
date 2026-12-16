# Same sherpa-onnx 2.0.4 setup as App/Engine/PiperEngine.swift: vits model + tokens + lexicon (own or shared).
import sys, os, json, sherpa_onnx, soundfile as sf
folder, out = sys.argv[1], sys.argv[2]
manifest_model = sys.argv[3]
speaker = int(sys.argv[4]) if len(sys.argv) > 4 else 0
d = os.path.dirname(manifest_model)
lex = os.path.join(d, "lexicon.txt")
if not os.path.exists(lex): lex = "/home/claude/piper_test/lexicon-en-us.txt"
cfg = sherpa_onnx.OfflineTtsConfig(model=sherpa_onnx.OfflineTtsModelConfig(
    vits=sherpa_onnx.OfflineTtsVitsModelConfig(model=manifest_model, lexicon=lex, tokens=os.path.join(d, "tokens.txt")),
    num_threads=2))
tts = sherpa_onnx.OfflineTts(cfg)
text = "Welcome to Pocket Narrator. It's 3:45 pm, and this voice was added from a Hugging Face link."
a = tts.generate(text, sid=speaker, speed=1.0)
sf.write(out, a.samples, a.sample_rate)
print(f"spoke {len(a.samples)/a.sample_rate:.1f}s at {a.sample_rate} Hz, speakers={tts.num_speakers}")
