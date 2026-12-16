# Setup guide (for you, the owner)

Plain steps to go from this folder to the App Store. Do them in order. You don't need a Mac.
Each step says what **you** do; the coding agent does everything else.

---

## 1. Put the project on GitHub (10 min)

1. Make a free GitHub account if you don't have one.
2. Create a new **private** repository, e.g. `Pocket-Narrator` (already made: starchip942/Pocket-Narrator). Leave it empty.
3. Upload this whole folder to it (or ask Claude Code to do it for you).
4. Open the **Actions** tab. The "Build & test" workflow runs by itself:
   - "Core logic tests" runs on Linux (cheap).
   - "iOS simulator build + screenshots" builds the app on a cloud Mac and saves screenshots.
     Open the run → **Artifacts** → `screenshots`.

The first build may show a few compile errors, because the app was written without Xcode.
Give the error log to the coding agent; it fixes them.

## 2. Join the Apple Developer Program ($99/year)

1. Go to developer.apple.com → Account → enroll as an **Individual**.
2. Wait for approval (often 1–2 days).
3. Note your **Team ID** (Account → Membership details). You'll need it in step 6.

## 3. Choose your app's name and ID

1. Pick the final name (ideas in `docs/APP-STORE-LISTING.md`).
2. Pick a bundle ID, e.g. `com.yourname.pocketnarrator`.
3. Tell the coding agent. It updates `project.yml`, `fastlane/Appfile`, `App/Support/AppConfig.swift`
   and `StoreKit/Products.storekit` (the Pro product ID becomes `com.metesahin.pocketnarrator.pro.monthly`).

## 4. App Store Connect: app, money, Pro subscription

1. appstoreconnect.apple.com → **Business**: sign the **Paid Apps Agreement**, add bank account and tax forms.
2. Apply for the **App Store Small Business Program** (Apple's commission drops to 15%).
3. **Apps → +** → New App: your name, bundle ID, primary language English.
4. In the app → **Subscriptions → +**. First create a subscription group:
   - Subscription group reference name: `Pro`
   - Type: **Auto-Renewable Subscription**
   - Reference name: `Pro Monthly`
   - Product ID: `com.metesahin.pocketnarrator.pro.monthly` (must match AppConfig.swift)
   - Duration: **1 month**
   - Price: **$4.99** per month
   - Add a second subscription in the same group: reference name "Pro Yearly", duration **1 year**, price
     **$29.99**, product ID `com.metesahin.pocketnarrator.pro.yearly`, with the same free 1-week introductory offer.
   - Introductory Offer: **Free**, **1 week**, for **new subscribers** only
   - Display name "Pro", description "Unlock the Pro voices with a monthly subscription. New subscribers get a 7-day free trial."
   - Upload a review screenshot of the Pro screen.
   - The first subscription must be submitted together with app version 1.0.0.
5. In Certificates, Identifiers & Profiles → your App ID → enable **Increased Memory Limit**
   (the big Pro voices need it).
6. In App Information → **License Agreement**, keep Apple's standard EULA (https://www.apple.com/legal/internet-services/itunes/dev/stdeula/) or paste your own terms. Enter the **Privacy Policy URL** (the hosted `docs/privacy-policy.md`).

## 5. AdMob (free)

1. admob.google.com → sign in with Google → add your iOS app.
2. Create **one ad unit**, type **Rewarded**.
3. Add payment details (AdMob pays you).
4. Send the agent your **App ID** (`ca-app-pub-…~…`) and **ad unit ID** (`ca-app-pub-…/…`).
   It replaces Google's test IDs in `project.yml` and `AppConfig.swift`.
5. In AdMob → Privacy & messaging, create a **GDPR consent message** (needed for EU users).
6. Host an `app-ads.txt` file on your website if you have one (AdMob shows the exact line).

Until you do this, the app uses Google's **test ads** — safe to tap, never pay out.

## 6. Automatic TestFlight builds

1. App Store Connect → **Users and Access → Integrations → App Store Connect API** → generate a key
   with **App Manager** access. Download the `.p8` file (only possible once!).
2. On your PC, turn the file into one line of text:
   - Windows PowerShell: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("AuthKey_XXXX.p8"))`
3. GitHub repo → **Settings → Secrets and variables → Actions → New repository secret**, add:
   | Name | Value |
   |---|---|
   | `ASC_KEY_ID` | the key's ID (10 characters) |
   | `ASC_ISSUER_ID` | the Issuer ID shown above the keys |
   | `ASC_KEY_P8_BASE64` | the long line from step 2 |
   | `APPLE_TEAM_ID` | your Team ID |
   | `APP_IDENTIFIER` | your bundle ID |
4. Actions → **TestFlight** → **Run workflow**. About 20–40 minutes later the build appears in
   App Store Connect → TestFlight.
5. Install **TestFlight** on your iPad and iPhone, accept the invite, install the app.
6. Test the Pro subscription, including the free trial, with a **Sandbox** account (App Store Connect → Users and Access → Sandbox).

**Test on an iPhone 11 if you can** (a friend's phone, invited through TestFlight). Kokoro must work there.

## 7. Release

1. Host the privacy policy (`docs/privacy-policy.md`) somewhere public, e.g. GitHub Pages. Put the link in
   App Store Connect and tell the agent (it goes in `AppConfig.swift`).
2. Fill in the listing from `docs/APP-STORE-LISTING.md`, screenshots from the real app.
3. App Privacy questionnaire: answers are in `docs/APP-REVIEW-NOTES.md`.
4. Paste the review notes from `docs/APP-REVIEW-NOTES.md`.
5. Pick the TestFlight build → **Add for Review** → **Submit**.

---

### What costs money

| What | Cost |
|---|---|
| Apple Developer Program | $99 / year |
| GitHub (private repo, Actions) | Free plan: 2,000 min/month; macOS minutes count 10×, so ~200 Mac minutes ≈ 5–8 TestFlight builds |
| AdMob | Free (it pays you) |
| Model hosting | Free (Hugging Face) for now |

## Capabilities the app uses

Automatic signing turns these on for the App ID the first time it builds. If it doesn't, enable them in
Certificates, Identifiers & Profiles > Identifiers > your app:
- **Increased Memory Limit** (bigger voice models)
- **Background GPU Access** (long "save only" readings that continue after leaving the app, iOS 26+)

## The Mac app

The Mac version is a separate native build (scheme `PocketNarratorMac`) with the **same bundle ID** as the iPhone/iPad
app, so it's one App Store listing and Pro bought on one works on the other (Universal Purchase).
1. App Store Connect > your app > **Add Platform > macOS**. It shares the app record, name, subscriptions and
   privacy answers.
2. Mac screenshots: at least one at 1280x800, 1440x900, 2560x1600 or 2880x1800.
3. GitHub Actions > TestFlight builds and uploads both the iOS and the Mac app. Mac TestFlight testers install
   it from the TestFlight app on their Mac.
4. The Mac app needs macOS 26 or later on an Apple silicon Mac (ZONOS's engine requires macOS 26; MLX needs
   Apple silicon).

