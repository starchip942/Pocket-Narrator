# Design

How the app looks and sounds, and why. Follow this for every new screen. Preview: `docs/design/ui-preview.png`
(an HTML mock-up of the SwiftUI screens; the real app uses SF Pro and the system's own bars and sheets).

## Principles

1. **Native first.** Standard SwiftUI components, with one exception: the tab bar is our own `AppTabBar`, a solid bar fixed to the bottom on iPhone and iPad (the system one floats on iOS 26 and moves to the top on iPad). Otherwise: `NavigationStack`, grouped `List`,
   sheets, swipe actions, `ContentUnavailableView`, system share sheet. They pick up the system look on
   each iOS release (Liquid Glass bars on iOS 26) with no custom code. Don't override bar appearances; the stars showing through bars and light controls is intended.
2. **One accent, used for meaning.** Warm starlight `#F2CC85` (Theme.accent) is only for: the primary action,
   the current selection, progress, and the PRO mark. Everything else is white, grey, or black.
   No indigo/violet, no gradients, no glows. Those are the most common tells of generated UI.
3. **Content over chrome.** The Speak screen is the text. Controls live in one bottom bar (voice + play),
   like the Music mini player. No cards wrapped around everything; grouping comes from list sections.
4. **Calm motion.** The stars drift very slowly to the left (1.6 to 3.2 pt/s, nearer stars faster), and a few
   twinkle *only while audio plays*. The drift pauses on hidden tabs and in the background. Nothing moves with
   Reduce Motion on. Button feedback ≤ 150 ms; SF Symbol replace transitions; one light haptic on play/stop.
5. **Every number is real and tabular.** Sizes come from the catalog or the disk, durations from the file.
   Use `.monospacedDigit()` for anything that counts.

## Tokens

| Token | Value | Use |
|---|---|---|
| background | `#000000` | the sky, every screen |
| surface | white 7.5% (`#131313`) | grouped rows, sheets |
| separator | white 10% | hairlines, secondary fills |
| accent | `#F2CC85` | primary button, selection, progress, PRO |
| onAccent | black | text/icons on accent |
| secondaryText | `#9E9E9E` | captions, metadata |
| warning | `#FF9E59` | errors and blockers only |
| gold | `#FFCC38` | the Pro diamond (top right of every tab) and the Pro page's symbols, nothing else |
| radius | button 14, sheet 20, field 10 | |

Type: SF Pro via system text styles only (`.largeTitle`, `.headline`, `.body`, `.footnote`, `.caption`), so
Dynamic Type works everywhere. No custom fonts.

Icons: SF Symbols only, one weight. No emoji, no `sparkles`, no decorative icons in headings.

## Writing

Based on Apple's HIG "Writing" guidance and its WWDC writing sessions.

- **Short and specific.** Say what happens: "Download 1.3 GB", not "Get started with powerful voices".
- **Sentence case** for everything except proper names and the App Store-style button "Restore Purchases".
- **No hype words:** unlock, seamless, powerful, elevate, studio-quality, magic, effortless, AI-powered.
  Say what the voice is: "Fuller, more natural voices. 25 speakers."
- **No exclamation marks, no emoji, no em dashes** in UI text. Use a period or a comma.
- **Name the device** ("on your iPhone") instead of "on-device".
- **Errors say what to do next:** "Not enough storage. This download needs 1.3 GB."
- Don't mention AI in the interface. It's a voice app; the technology isn't the point.

## Screens

| Screen | Structure |
|---|---|
| Create (tab) | Inline title, Clear (left) and Import (right). A rounded text box (about 40% of the screen height, 60% on iPad; empty, it offers "Try an example", only the first time the app is opened) with a counter row: "count / limit" for free users (5,000 for Kokoro, 500 on an ad try), turning orange when over, plus the time estimate. Under the box: status line (progress with pause), then the voice button and play/stop. |
| Voice (sheet) | A switch at the top: Voices or Voice settings. Voices: the models stacked, each with its name, PRO mark and, for the one in use, the chosen voice; tapping one opens its voices below it, one model at a time. Voice settings: Speed, the exported files' type and sample rate, and Voice quality. |
| Voices | One folded section per model (tap the name to open): voices with samples, size row, Download / Get Pro / Watch an ad. |
| Library | Rows with a round play button, title, "4:12 · Heart · 2 minutes ago". Swipe for Export / Delete. Empty state uses `ContentUnavailableView`. |
| Settings | Pro, precision per model (drill-in with size + memory per option), audio, storage, about. "Report a bug or suggestion" is a plain row above Acknowledgements; it opens a short form that states what is sent. |
| Welcome | One sheet in the style of Apple's "What's New": app name, one line, three facts with icons, Continue. |

On iPad, lists are as wide as Create's text box and centred under an inline title (`readableWidth()`), not stretched across the screen.

## Checklist for every change

- [ ] Uses a standard component where one exists
- [ ] Accent only on the primary action, selection or progress
- [ ] Works at the largest Dynamic Type size and with VoiceOver (labels on icon-only buttons)
- [ ] Tap targets at least 44 × 44 pt
- [ ] Copy passes the Writing rules above
- [ ] No motion that keeps running when nothing is changing

## Memory badges

Every model version is checked against the device's total memory (`DeviceCapability.memoryFit`):
- **No badge:** needs under 40% of memory.
- **Yellow triangle** (`Theme.tightFit`): 40 to 60%. Usable; "Tight fit on this iPhone. Close other apps if it stops."
- **Red octagon** (`Theme.tooLarge`): over 60%. Can't be downloaded, picked or used; "Needs more memory than this iPhone has."
Shown on the Voices tab, in Settings > Voice quality, and in the Pro page's "Works here" list.

