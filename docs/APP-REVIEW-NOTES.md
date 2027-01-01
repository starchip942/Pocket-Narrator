# App Review Notes for Pocket Narrator

## Part A: Notes for App Review

Paste the text below into the review notes field in App Store Connect.

```
Pocket Narrator is an English text-to-speech app. All speech is generated on the device. No account or sign-in is needed.

1. Offline test (free voice): Launch the app with Wi-Fi and cellular turned off. The free Kokoro voice is bundled and works from first launch. Enter some text and generate speech. Without Pro, Kokoro takes up to 5,000 characters at a time, or a longer text after an optional ad.

2. Pro subscription (sandbox): Pro is an auto-renewable subscription, monthly ($4.99) or yearly ($29.99), both in the subscription group "Pro". New subscribers get a 7-day free trial (Apple introductory offer). Use a sandbox tester account to start the trial or subscribe. The Pro screen shows the price, trial and renewal terms, links to the Terms of Use and Privacy Policy, and has Restore Purchases and Manage Subscription buttons. Restore Purchases brings back an existing subscription on another device.

3. Ad trial: Pro voice models are optional downloads. After a Pro model is downloaded, its card in the Voices tab shows "Watch an ad for 1 free try." One ad gives one generation of up to 500 characters. On the Create tab, pressing play with more than 5,000 characters and the free voice offers "Watch an ad to read it all", which reads that one text whole. There are no other ads. Until the app is live and Google has reviewed it, Google may have no ad to show. The app then says so, and the user can try again later, use up to 5,000 characters with the free voice, or get Pro.

4. Why downloads exist: The Pro voice models (Caramel 2, Phonon and VoxCPM2) are downloaded on request from Hugging Face. The app shows the size first.

5. Device support: Pro models need enough device memory. On devices that cannot run them, the model is greyed out with the reason shown. The app includes the Increased Memory Limit entitlement for the large Pro models.

6. Your voices (Pro): Voices > Your Voices > New voice from a recording. The user reads a short script aloud for 20 to 30 seconds (Record, then Stop; or picks an audio file) The first 30 seconds of the recording are kept on the device; Apple's on-device speech recognition (requiresOnDeviceRecognition) writes down its words; VoxCPM2 speaks in the voice on the device. Nothing is uploaded. The microphone and speech recognition are used only on this screen. Deleting the voice deletes the recording.

7. Imported models (Pro): Users can import English Piper voices (.onnx + .onnx.json) from Files or a Hugging Face link. These are model weights and data files only. They are read by code compiled into the app (sherpa-onnx). No code is downloaded or executed (guideline 2.5.2). A sample link to try: https://huggingface.co/rhasspy/piper-voices/tree/main/en/en_US/amy/medium

8. Bug reports and suggestions: Settings > Report a bug or suggestion. The user writes a message and presses Send. It goes to our own server with the app version, iOS version and device model, which the screen states. No name or email is asked for, and texts, audio and recordings are never attached. The server limits messages per sender per day. After a crash, the app asks once, at the next launch, whether to send a crash report to the same server; nothing is sent without the user pressing Send.
```

## Part B: App Privacy questionnaire checklist

For the owner of the App Store Connect "App Privacy" questions. These answers reflect the ad SDK (Google AdMob), the bug report form in Settings, and the crash report. The app's own text and audio are NOT collected.

What Google's ad SDK 12.14.0 and consent SDK 3.1.0 declare in their own privacy manifests (read Jan 1, 2027 with `scripts/ads_privacy.py`).
Purposes for every row except Crash Data: Third-Party Advertising, Developer's Advertising or Marketing, Analytics. Where the consent SDK also declares the type, add App Functionality.

| Data type | Linked to the user | Used to track | Purposes |
|---|---|---|---|
| Identifiers > Device ID | Yes | **Yes** | the three above |
| Usage Data > Advertising Data | Yes | No | the three above |
| Usage Data > Product Interaction | Yes | No | the three above + App Functionality |
| Location > Coarse Location | Yes | No | the three above + App Functionality |
| Diagnostics > Performance Data | No | No | the three above + App Functionality |
| Diagnostics > Crash Data | No | No | Analytics + App Functionality (the crash report people agree to send after a crash) |
| Diagnostics > Other Diagnostic Data | No | No | the three above + App Functionality (the form sends app version, iOS version and device model) |
| User Content > Customer Support | No | No | App Functionality only (the bug report form, not Google) |

"Not linked" holds because the server (`server/feedback`) stores no name, email, IP address or other identifier with a message.

- [ ] **Text and audio you create**: Do NOT declare. The text and generated audio stay on the device and are not collected.
- [ ] **Analytics and crash SDKs of our own**: None. The crash report comes from Apple's MetricKit and is sent only with consent; it is declared in the Crash Data row above. Do not declare any first-party analytics.

Important: Check these answers against Google's current AdMob data disclosure page before you submit. Google may update its SDK data collection details, and the answers must match the app's current build.
