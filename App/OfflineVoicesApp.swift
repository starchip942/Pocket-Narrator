import Combine
import SwiftUI
import TTSCore

@main
struct OfflineVoicesApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    @State private var settings: AppSettings
    @State private var models: ModelStore
    @State private var pro: ProStore
    @State private var library: LibraryStore
    @State private var ads: AdsManager
    @State private var clips: ClipPlayer
    @State private var controller: GenerationController
    @State private var imports: ImportStore
    @State private var customVoices: CustomVoiceStore
    @State private var crashes = CrashReporter()

    init() {
        DownloadManager.shared.reconnect() // pick up downloads that finished while the app was closed
        _ = NetworkWatch.shared // starts looking
        let settings = AppSettings()
        let models = ModelStore(settings: settings)
        let pro = ProStore()
        let library = LibraryStore()
        _settings = State(initialValue: settings)
        _models = State(initialValue: models)
        _pro = State(initialValue: pro)
        _library = State(initialValue: library)
        _ads = State(initialValue: AdsManager())
        let clips = ClipPlayer()
        _clips = State(initialValue: clips)
        let imports = ImportStore(settings: settings)
        let controller = GenerationController(settings: settings, models: models, pro: pro, library: library, imports: imports,
                                              clips: clips)
        _imports = State(initialValue: imports)
        _controller = State(initialValue: controller)
        _customVoices = State(initialValue: CustomVoiceStore(controller: controller, settings: settings))
    }

    var body: some Scene {
        WindowGroup { root }
    }

    private var root: some View {
            RootView()
                .environment(settings)
                .environment(models)
                .environment(pro)
                .environment(library)
                .environment(ads)
                .environment(clips)
                .environment(controller)
                .environment(imports)
                .environment(customVoices)
                .environment(crashes)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
    }
}

/// Lets iOS hand back finished background model downloads (spec §8).
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
                     completionHandler: @escaping () -> Void) {
        if identifier == DownloadManager.sessionID {
            DownloadManager.shared.backgroundCompletionHandler = completionHandler
            DownloadManager.shared.reconnect()
        } else {
            completionHandler()
        }
    }
}

/// iPhone and iPad: four tabs with a fixed bar along the bottom (AppTabBar), instead of the system TabView,
/// which floats on iOS 26 and sits at the top on iPad. Every section stays alive, so switching keeps its place.
struct RootView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(GenerationController.self) private var controller
    @Environment(ModelStore.self) private var models
    @Environment(ProStore.self) private var pro
    @Environment(CrashReporter.self) private var crashes
    @Environment(\.scenePhase) private var scenePhase
    @State private var selection: AppTab = RootView.firstTab
    /// The on-screen keyboard is up. Like the system tab bar, ours goes under the keyboard instead of riding on top of it.
    @State private var keyboardShown = false

    private var sections: some View {
        ZStack {
            ForEach(AppTab.allCases) { tab in
                let isSelected = tab == selection
                content(for: tab)
                    .environment(\.starfieldActive, isSelected)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
                    .accessibilityHidden(!isSelected)
            }
        }
    }

    var body: some View {
        @Bindable var controller = controller

        layout
        .sheet(isPresented: Binding(
            get: { !settings.hasSeenOnboarding },
            set: { if !$0 { settings.hasSeenOnboarding = true } }
        )) {
            WelcomeSheet()
                .interactiveDismissDisabled()
        }
        .sheet(item: $controller.blocker) { blocker in
            BlockerSheet(blocker: blocker)
                .presentationDetents([.medium])
        }
        .alert("\(AppConfig.appName) closed unexpectedly", isPresented: Binding(
            get: { crashes.isAsking && settings.hasSeenOnboarding && controller.blocker == nil },
            set: { _ in } // the buttons decide
        )) {
            Button("Send") { crashes.send() }
            Button("Don't Send", role: .cancel) { crashes.discard() }
        } message: {
            Text("Send a crash report to help fix it? It says where in the app it stopped, with the app version, iOS version and your device model. Your texts and recordings are never sent.")
        }
        .onChange(of: [settings.wifiOnlyDownloads, NetworkWatch.shared.onMobileData]) { models.followWiFiSetting() }
        .onChange(of: scenePhase) { _, now in
            guard now == .active else { return }
            // Space may have been freed or a subscription may have ended while the app was away.
            models.refresh()
            Task { await pro.refreshEntitlement() }
        }
        .task {
            await controller.warmUpIfNeeded()
            if StoreDemo.downloadsVoice, let variant = models.variantToShow(settings.selectedModel) {
                models.download(variant)
                while case .downloading = models.downloads[variant.id] { try? await Task.sleep(for: .seconds(1)) }
            }
            if let text = StoreDemo.textToRead { controller.speak(text) }
        }
        .onChange(of: pro.ownsPro && models.variantToRun(.proDefault) != nil, initial: true) { _, ready in
            // Pro's best model becomes the voice once, the first time it's ready, unless another Pro voice is in use.
            guard ready, !settings.startedWithProDefault else { return }
            settings.startedWithProDefault = true
            if settings.selectedModel.tier == .free, settings.selectedImportID == nil {
                settings.selectBuiltIn(.proDefault, voice: VoiceCatalog.defaultVoice(for: .proDefault))
            }
        }
    }

    private var layout: some View {
        // The bar sits below the content, not over it: with safeAreaInset the lists didn't learn about the bar
        // (NavigationStack doesn't pass it on), so their last rows stayed under it and bounced back when scrolled to.
        VStack(spacing: 0) {
            sections
                .frame(maxHeight: .infinity)
            if !keyboardShown {
                AppTabBar(selection: $selection)
            }
        }
            // With a Magic Keyboard, iPad keeps room for its thin shortcut bar as long as the text box has the focus.
            // That lifted the tab bar off the bottom edge.
            .ignoresSafeArea(Platform.isPad && !keyboardShown ? .keyboard : [], edges: .bottom)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
                // A hardware keyboard on iPad only shows a thin shortcut bar; keep the tab bar then.
                let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect
                keyboardShown = (frame?.height ?? 300) > 150
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                keyboardShown = false
            }
    }
}

extension RootView {
    /// CI screenshots open a chosen tab with the launch argument `-ScreenshotTab voices`. Debug builds only.
    static var firstTab: AppTab {
        #if DEBUG
        if let name = UserDefaults.standard.string(forKey: "ScreenshotTab"), let tab = AppTab(rawValue: name) { return tab }
        #endif
        return .speak
    }

    @ViewBuilder func content(for tab: AppTab) -> some View {
        switch tab {
        case .speak: HomeView()
        case .voices: VoicesView()
        case .library: LibraryView()
        case .settings: SettingsView()
        }
    }
}

extension GenerationController.Blocker: Identifiable {
    var id: String { String(describing: self) }
}
