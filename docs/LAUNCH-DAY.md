# Launch plan: Pocket Narrator 1.0.0

The shortest path from "I bought the Apple Developer account" to "it's on my iPhone through TestFlight".
The detailed how-to for each step is in SETUP-GUIDE.md.

## Before the account (do any time, no Apple account needed)

1. **First test build on GitHub's Macs.** The code goes to your Pocket-Narrator repo, and GitHub builds it (no
   signing needed). Compile errors get fixed now, not on launch day.
2. **AdMob** (free, admob.google.com): add the iOS app, make one **Rewarded** ad unit, make the GDPR consent message.
   Keep the **App ID** (has a `~`) and **ad unit ID** (has a `/`).
3. **Privacy policy link.** docs/privacy-policy.md has to be on a public web page. Options: GitHub Pages
   (free for public repos), Google Sites, or any website you have.
4. **Pick your bundle ID**, e.g. `com.yourname.pocketnarrator`. It can't be changed after the first upload.

## Account day (about 1 hour of your time)

Do these in App Store Connect / developer.apple.com, in this order:
1. **Business**: sign the Paid Apps Agreement, add bank and tax info. Subscriptions don't work until this is done.
2. **Small Business Program**: apply (Apple's cut drops from 30% to 15%).
3. **New App**: name Pocket Narrator, your bundle ID, English, version 1.0.0. Add platform **macOS** too.
4. **Subscriptions**: group "Pro" with Monthly ($4.99) and Yearly ($29.99), each with a 1-week free intro offer.
   Product IDs: `<bundle id>.pro.monthly` and `<bundle id>.pro.yearly`.
5. **API key** (Users and Access > Integrations): App Manager access, download the .p8 once. Put the 5 values in
   GitHub > Settings > Secrets (table in SETUP-GUIDE.md step 6).

**Then send me:** Team ID, bundle ID, AdMob App ID + ad unit ID, privacy policy link, the name and contact email
for the policy. I run `scripts/set_identity.py` (puts them in every file at once), push, and start the TestFlight
build. About 30–40 minutes later it's in TestFlight.

## First days on TestFlight

Go through DEVICE-TEST-CHECKLIST.md on your iPad (and an iPhone if you can, ideally an iPhone 11).
Send me anything that looks wrong; a screenshot or a screen recording helps most.

## Submit

Listing text (APP-STORE-LISTING.md), screenshots from the real app, App Privacy answers and review notes
(APP-REVIEW-NOTES.md), then Add for Review. The first subscriptions are submitted with version 1.0.0.
