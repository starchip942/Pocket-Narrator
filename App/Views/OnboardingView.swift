import SwiftUI

/// First-launch sheet in the style of Apple's own "What's New" screens: three facts, one button.
/// Kokoro is bundled, so the app is ready the moment this closes.
struct WelcomeSheet: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        ZStack {
            StarfieldView()
            GeometryReader { page in
            ScrollView { // with large text sizes it's longer than a small iPhone's screen
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 40)
                Text(AppConfig.appName)
                    .font(.largeTitle.bold())
                Text("Turn any text into speech.")
                    .font(.title3)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.top, 4)

                VStack(alignment: .leading, spacing: 28) {
                    row("lock", "Private",
                        "What you type stays yours. No account, no sign-up.")
                    row("text.badge.checkmark", "No filters",
                        "It reads any text you give it, word for word.")
                    row("infinity", "Free & Unlimited",
                        "54 voices, free. Make as many readings as you like.")
                }
                .padding(.top, 44)

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 32)
            .frame(maxWidth: 560, minHeight: page.size.height)
            .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            }
            // Always on screen: this sheet can't be closed any other way.
            .safeAreaInset(edge: .bottom) {
                Button("Continue") { settings.hasSeenOnboarding = true }
                    .buttonStyle(.primary)
                    .padding(.horizontal, 32)
                    .padding(.bottom, 24)
                    .frame(maxWidth: 560)
            }
        }
    }

    private func row(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: icon)
                .font(.title2)
                .foregroundStyle(Theme.accent)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(text).font(.subheadline).foregroundStyle(Theme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

