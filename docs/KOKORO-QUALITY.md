# Kokoro's sound: what helps and what doesn't

Checked on Dec 21, 2026.

## FP16 against FP32

24 sentences (6 voices, 4 texts), same sounds and the same random noise:

| Compared with FP32 | Same length | Spectrum difference | Signal to difference |
|---|---|---|---|
| FP16 (our file) | 24 of 24 | 2.0 dB | 20.5 dB |
| FP32 again, different random noise | 24 of 24 | 1.9 dB | 21.9 dB |
| 8-bit | 10 of 24 | 10.3 dB | -1.7 dB |

FP16 is as close to FP32 as FP32 is to itself, so FP16 is the default at half the size. 8-bit really is different.

## Newer model

There is no newer English Kokoro than v1.0 (January 2025), which the app already runs in full.

## Upscaling to 48 kHz: LavaSR, in the app since Dec 22, 2026

Kokoro makes 24 kHz audio, so nothing above 12 kHz: that's the slightly closed-in sound. Two small models by the same
author can add the missing part. Both were tested keeping Kokoro's own sound below 11 kHz.

| | Kokoro, predicted quality (NISQA, 1 to 5) | Better than plain in | Real recordings, distance to the true highs |
|---|---|---|---|
| Plain Kokoro | 4.61 | | 2.8 |
| NovaSR (52 KB) | 4.61 | 12 of 24 | 2.0 |
| LavaSR v2, raw | 4.73 | 16 of 24 | 1.8 |
| **LavaSR v2, as in the app** | **4.72** | | |

(24 Kokoro readings: 6 voices, 4 texts. 40 real recordings by 10 speakers from Hi-Fi TTS, which neither model was trained
on, cut to 24 kHz and restored; lower is closer.) NovaSR used the way its author publishes it made Kokoro slightly
worse (4.50), because it rebuilds everything above 8 kHz. Its author recommends LavaSR too. On 13 Caramel 2 clips LavaSR
was further from the original than plain audio: Caramel's own highs are weak, so it isn't used there.

**LavaSR's hiss.** The raw model adds a constant faint noise above 17 kHz, also in silent pauses. The app ends the new
part at 17.5 kHz and never lets it be louder than the voice's own top end at that moment, which makes pauses silent
again and costs nothing in the score.

**Cost:** 28 MB more in the app. Twice as many samples, so Library files are now 16-bit instead of 32-bit and take the
same space as before. Speed on an iPhone isn't measured yet; the work is small next to Kokoro's own.

NISQA is a prediction, not listeners. The owner compared all three by ear on Dec 22, 2026 and chose LavaSR.
