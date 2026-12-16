# Voice cloning test (Your voices)

> ZONOS3-Mini is not in 1.0: its Swift package is macOS-only and needs an mlx-swift version that conflicts with speech-swift. See project.yml.

December 2026, on a Colab T4 with the full-precision models (the app runs the 8-bit / MLX builds of the same models).

**Setup.** 4 real speakers from LibriSpeech test-clean (2 women, 2 men). For each: a ~25 s "recording" made of
their sentences, and one different clip of the same person. Every model read the same new sentence:
"Hi, this is my own voice, made with Pocket Narrator. I can read anything you write, from a short note to a whole
chapter of a book."

**Scoring.** Speaker similarity to the recording with SpeechBrain ECAPA-TDNN (VoxCeleb, a separate speaker-ID
model; 1.0 = identical). WavLM-base-plus-sv was also run but rates everything 0.95–0.98, too coarse to separate
the methods. Whisper small.en checked the words: every output was word-perfect.

| Average of 4 speakers (ECAPA) | 25 s recording | 10 s recording |
|---|---|---|
| Same real person, another clip (ceiling) | 0.878 | |
| VoxCPM2, recording + its words | **0.880** | 0.846 |
| VoxCPM2, recording only | 0.829 | |
| ZONOS3-Mini voice print (the app until now) | 0.809 | 0.804 |
| ZONOS3-Mini stock voice, not cloned | 0.134 | |
| A different real person | 0.079 | |

Per speaker, VoxCPM2 + words: 0.881 / 0.830 / 0.884 / 0.925; ZONOS: 0.788 / 0.776 / 0.791 / 0.881.

**What the app does with this.**
- New voices use VoxCPM2 with the recording and its words (Apple on-device speech recognition) wherever VoxCPM2
  fits in memory, ZONOS3-Mini otherwise. Both work from the same saved recording.
- The app asks for 20–30 s: VoxCPM2 gained from 10 s to 25 s on every speaker; ZONOS didn't change.
- The audio files are in "Voice clone test.zip" (sent in chat, Dec 14).

**Limits.** LibriSpeech is clean audiobook audio; a phone in a normal room is noisier. These models may have seen
LibriSpeech in training. Recheck with a real phone recording on the first device build.
