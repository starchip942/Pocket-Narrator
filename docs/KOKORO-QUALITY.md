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


## Pauses and passes (Dec 22, 2026)

Reported: "12 pm" sounded wrong and some words were cut. The model gives the length of every sound, so each added pause
could be checked against the word it landed in (6 texts, 4 voices):

- sherpa-onnx's `silence_scale` is 0.2 by default: every silence over 0.2 s is cut to a fifth, about 1.1 s per reading.
- The old PauseShaper put 63 pauses back; **26 were inside a word or phrase**, up to 0.41 s, often in "twelve p.m.",
  "at five", "picked up". A p, t or k is as quiet as a comma.

Ways of running it, 17 texts, 3 voices (NISQA-TTS and UTMOS predict how natural speech sounds, 1 to 5):

| | Adam | Heart | Michael |
|---|---|---|---|
| Before | 4.22 / 4.13 | 4.18 / 4.35 | 4.38 / 3.86 |
| One pass per sentence, joined raw (kokoroweb.app) | 4.20 / 4.14 | 4.17 / 4.31 | 4.33 / 3.91 |
| Whole part, natural pauses | 4.38 / 4.25 | 4.26 / 4.39 | 4.38 / 3.99 |
| **Sentences in small groups, natural pauses (now)** | 4.33 / 4.25 | 4.24 / 4.40 | 4.45 / 3.97 |

kokoroweb.app runs the same model on the GPU in FP32. Its advantage was only that it leaves the audio alone.
Whisper large-v3-turbo hears every time, date and price in the test texts correctly.

Tried and dropped: style vectors meant for longer texts on very short lines ("Hello."): no better.

## Loudness and accent (Dec 22, 2026)

**Loudness.** The 54 sample clips ran from -29.7 (Nova) to -16.9 LUFS (Sara), with Caramel 2 and VoxCPM2 at -16. Kokoro and
imported Piper voices now go through the same `VoiceMastering` as the Pro voices, at any sample rate.

**Accent.** The British voices were trained on misaki's British sounds but were given American ones ("hˈɑt" for "hot"). They
now get the British dictionaries. Names, homographs and guessed words exist only in American, so `BritishSounds` converts
them. Not yet judged by ear or by a quality predictor.
