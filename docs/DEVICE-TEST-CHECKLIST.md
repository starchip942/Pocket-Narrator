# On-device test checklist (TestFlight)

Things that can only be checked on a real iPhone or iPad. Tick them off; send anything odd with a screenshot.
Use a Sandbox account for purchases (App Store Connect > Users and Access > Sandbox).

## Create and play
- [ ] Type a short text, Play. It says "Making the audio", then plays the whole reading, and it's in the Library.
- [ ] Paste 6,000+ characters with Kokoro, not Pro: the counter turns orange past 5,000 and Play offers Pro or an ad.
- [ ] Numbers and money read as words: "It's 3:45 pm and costs $12.50."
- [ ] Stop in the middle: it stops at once; Library shows it "Stopped early".
- [ ] Lock the phone while a reading plays: lock screen shows the title; pause/play there works.
- [ ] Phone call or Siri during playback: it pauses, then carries on.
- [ ] Import a .txt (also one saved in Windows Notepad), a PDF and an RTF file.
- [ ] Close the app with text in the box, reopen: the text is still there.
- [ ] Play a text, then Play again without changing it: the same recording plays at once and the Library gets no second copy.
      Change the voice or speed: it's made again.
- [ ] Type a text, Clear, then swipe left with three fingers: the text is back. The same after importing a file over it.
- [ ] New install: the empty text box offers "Try an example". After using it and Clear, or after reopening the app, it's gone.
- [ ] iPad with a Magic Keyboard: tap the text box, type, switch tabs. The tab bar stays on the bottom edge.
- [ ] Voice button on Create: tap each model, its voices open below it and the last one closes. Voice settings has Speed and quality.
- [ ] Pick a voice whose model isn't downloaded, Play: the message has a Download button, shows the progress, and closes when it's done.

## Voices and models
- [ ] Kokoro works on the first launch with no internet (airplane mode).
- [ ] Kokoro on headphones: clearer s and t sounds than the last build, no hiss in the pauses, no lisping. Is it as fast as before?
- [ ] Voice menu: samples play; favorite a voice; recent voices appear.
- [ ] ZONOS3-Mini: not in 1.0 (check it does not appear anywhere).
- [ ] Pro page: Caramel 2 is at the top, its samples play, and Download works once Pro is unlocked. When it's ready it becomes the voice by itself.
- [ ] Caramel 2: a short sentence, a full page, and both voices. Note how long a page takes on each device.
- [ ] Caramel 2: leave the app in the middle of a reading and come back; it carries on and nothing crashes.
- [ ] Phonon: download it (117 MB). The first reading takes a little longer; later ones start quickly. Try an American, a British and a character voice.
- [ ] Phonon: a full page on the oldest iPhone you have. Leave the app halfway; it carries on or picks up when you return.
- [ ] Download VoxCPM2 (on an iPad Pro or recent iPhone); yellow/red memory badges look right for the device.
- [ ] Read a paragraph with each Pro voice; delete a model and download it again.
- [ ] iPhone 11 (or the oldest you have): Kokoro reads a long text without crashing.

## Pro
- [ ] Pro page shows the price and the 7-day trial; Start Free Trial with a Sandbox account unlocks Pro.
- [ ] Restore Purchases on a second device (or after reinstalling) brings Pro back.
- [ ] Text over 5,000 characters, Kokoro, not Pro: Play, "Watch an ad to read it all". After closing the ad the reading starts by
      itself and covers the whole text. Change a word and Play: it offers an ad again.
      Stop a reading after its first part, then Play again: it also offers an ad, whichever voice is chosen.
- [ ] The same, but close the app during the reading, reopen, Play: it reads without another ad.
- [ ] Apple's copy before AdMob has approved the app: "Watch an ad to read it all" says Google has no ad to show, and the text is still in the box.
- [ ] The same in airplane mode, and closing the ad early: a message says why, and the text is still in the box.
- [ ] Watch an ad (not Pro): one try of a Pro voice, up to 500 characters.
- [ ] Add 3 texts to the queue; they're made one after another into the Library. Remove one; stop the current one.
- [ ] Close the app while the queue runs, reopen: the unfinished one is still in the queue.

## Your voices (Pro)
- [ ] New voice: read the script, the timer counts, Stop after ~25 s, Listen plays it back, Make Voice.
- [ ] Allow speech recognition when asked. The new voice is selected; Play reads in your voice (VoxCPM2 on
      big devices). Does it sound like you?
- [ ] Try "Use an audio file instead" with a voice memo.
- [ ] Delete the voice; the voice menu falls back to a normal voice.

## Imports (Pro)
- [ ] Paste huggingface.co/rhasspy/piper-voices/tree/main/en/en_US: a list of voices appears; pick one; it
      downloads and becomes the voice.
- [ ] Read "My friend Zendaya posted a TikTok about MrBeast" with it: every word is spoken.
- [ ] Paste hexgrad/Kokoro-82M: it says Kokoro is already in the app.
- [ ] Paste csukuangfj/sherpa-onnx-paraformer-en-2024-03-09 (speech recognition): refused in seconds, nothing downloads.

## Library and export
- [ ] Export as MP3, M4A, WAV and Apple Lossless; open each in Files.
- [ ] Voice settings: change the file type and sample rate, close the app, reopen: still set, and an export uses them.
- [ ] Share to Messages/AirDrop. Delete a recording.

## After the second bug hunt (2027-01-01), not tried on a device yet

- [ ] VoxCPM2 (8 GB device): press Play and go to the Home Screen within the first seconds, then come back. The app is still open
      and the reading goes on. The same while it says "Loading VoxCPM2". Loading may take longer than before.
- [ ] Switch VoxCPM2 between FP16 and FP8 (12 GB device, both downloaded) and press Play: no "not enough free memory".
- [ ] Queue three texts with Kokoro, press Play and leave the app. All three are in the Library later.
- [ ] Close the app from the app switcher in the middle of a long reading. The Library has the part that was made, "Stopped early".
- [ ] iPhone with 4 or 6 GB: the Pro page says above the prices that Caramel 2 and VoxCPM2 don't run on it.
