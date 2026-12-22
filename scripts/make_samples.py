"""Generate the bundled sample clips (spec §7): real outputs of each model, same words.

usage: python make_samples.py <which> <out_dir>
  which = kokoro | zonos | voxcpm2
Kokoro goes through LavaSR and the mastering like in the app, so its clips are 48 kHz at -16 LUFS (needs Swift, for scripts/upscale).
Writes <model>_<voice>.wav (native sample rate); encoding to AAC happens afterwards with ffmpeg.
"""
import pathlib, subprocess, sys, time
import numpy as np
import soundfile as sf

TEXT = "Hi, it's good to meet you. Give me a story, an article, or a page of your own, and I'll read it to you."
# The same words in Kokoro's sounds, from the app's own word guesser (MisakiG2P), one pass per KokoroPhrasing.
SOUNDS = {
    "us": "hˈI, ɪts ɡˈʊd tə mˈit ju. ɡˈɪv mˌi ɐ stˈɔɹi, ɐn ˈɑɹTəkᵊl, ɔɹ ɐ pˈAʤ ʌv jʊɹ ˈOn, ænd ˌIl ɹˈid ɪt tə ju.",
    "gb": "hˈI, ɪts ɡˈʊd tə mˈiːt juː. ɡˈɪv mˌiː ɐ stˈɔːɹi, ɐn ˈɑːtɪkᵊl, ɔː ɐ pˈAʤ ɒv jɔː ˈQn, and ˌIl ɹˈiːd ɪt tə juː.",
}
which, out = sys.argv[1], sys.argv[2]


ROOT = pathlib.Path(__file__).resolve().parent.parent


def upscale(files):
    """The app's own upscaler and mastering (TTSCore) on 24 kHz WAV files, in place."""
    subprocess.run([sys.executable, str(ROOT / "scripts/fetch_kokoro.py"), "--lavasr"], check=True)
    subprocess.run(["swift", "run", "-c", "release", "--package-path", str(ROOT / "scripts/upscale"), "upscale",
                    str(ROOT / "BundledModels/Kokoro/lavasr.safetensors"), *files], check=True)


def norm(w):
    w = np.asarray(w, dtype=np.float32)
    peak = float(np.abs(w).max())
    return w * (0.9 / peak) if peak > 0.95 else w


if which == "kokoro":
    from kokoro_onnx import Kokoro
    k = Kokoro("models/kokoro-v1.0.onnx", "models/voices-v1.0.bin")
    made = []
    for v in sorted(k.get_voices()):  # all 54
        s, sr = k.create(SOUNDS["gb" if v[0] == "b" else "us"], voice=v, speed=1.0, is_phonemes=True)
        made.append(f"{out}/kokoro_{v}.wav")
        sf.write(made[-1], norm(s), sr, subtype="PCM_16")
        print(v, flush=True)
    upscale(made)

elif which == "zonos":
    import torch
    from transformers import AutoModel
    torch.set_num_threads(2)
    m = AutoModel.from_pretrained("Zyphra/ZONOS3-Mini-hf", trust_remote_code=True, dtype=torch.float32)
    for v in ["Savannah", "Wyatt", "Imogen", "Rupert", "Cillian", "Jett", "Thaddeus", "Willow", "Morgana", "Sakura"]:
        t0 = time.time()
        with torch.inference_mode():
            o = m.generate(TEXT, voice=v, seed=1)
        sf.write(f"{out}/zonos3Mini_{v.lower()}.wav", norm(o.waveform.numpy()), o.sampling_rate, subtype="PCM_16")
        print(v, round(time.time() - t0, 1), flush=True)

elif which == "voxcpm2":
    import torch
    from voxcpm import VoxCPM
    torch.set_num_threads(2)
    torch.manual_seed(1)
    m = VoxCPM.from_pretrained("openbmb/VoxCPM2", load_denoiser=False)
    sr = m.tts_model.sample_rate
    w = m.generate(text=TEXT, cfg_value=2.0, inference_timesteps=10)
    sf.write(f"{out}/voxcpm2_default.wav", norm(w), sr, subtype="PCM_16")
    print("voxcpm2", sr, flush=True)
