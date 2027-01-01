import SwiftUI
import TTSCore

/// Settings > Report a bug or suggestion. Sends one message to the owner's inbox (server/feedback), which also limits
/// how many one sender can send a day.
struct FeedbackView: View {
    /// Kept by Settings, so going back and forth doesn't lose what was typed.
    @Binding var message: String
    @Binding var kind: Feedback.Kind
    @State private var isSending = false
    @State private var outcome: Feedback.Outcome?
    @FocusState private var isTyping: Bool

    var body: some View {
        ZStack {
            StarfieldView()
            List {
                if outcome == .sent {
                    Section {
                        Text("Sent. Thank you.")
                        Button("Write another") { outcome = nil }
                    }
                    .skyRow()
                } else {
                    form
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .readableWidth()
        }
        .navigationTitle("Bug or suggestion")
        .inlineTitle()
        .task {
            guard let text = StoreDemo.feedbackToSend else { return }
            await send(Self.feedback(.test, text))
        }
    }

    @ViewBuilder private var form: some View {
        Section {
            Picker("Kind", selection: $kind) {
                Text("Bug").tag(Feedback.Kind.bug)
                Text("Suggestion").tag(Feedback.Kind.idea)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField(kind == .bug ? "What went wrong, and what were you doing?" : "What would you add or change?",
                      text: $message, axis: .vertical)
                .lineLimit(5...14)
                .focused($isTyping)
                .disabled(isSending) // it's cleared once sent, and words added meanwhile would go with it
        } footer: {
            VStack(alignment: .leading, spacing: 8) {
                if Feedback.length(of: message) > Feedback.characterLimit {
                    Text("\(Feedback.length(of: message).formatted()) / \(Feedback.characterLimit.formatted()) characters")
                        .monospacedDigit().foregroundStyle(Theme.warning)
                }
                Text("Your message is sent with the app version (\(Self.appVersion)), \(Self.system) and your device model (\(Self.deviceModel)). Your texts and recordings are never sent.")
            }
        }
        .skyRow()

        Section {
            Button {
                isTyping = false
                Task { await send(Self.feedback(kind, message)) }
            } label: {
                HStack {
                    Text(isSending ? "Sending" : "Send")
                    if isSending {
                        Spacer()
                        ProgressView()
                    }
                }
            }
            .disabled(isSending || !Feedback.canSend(message))
        } footer: {
            if let problem { Text(problem).foregroundStyle(Theme.warning) }
        }
        .skyRow()
    }

    private var problem: String? {
        switch outcome {
        case .limitReached: return "That's the limit for now. Your message is still here, so you can send it tomorrow."
        case .failed: return "It wasn't sent. Check your connection and try again."
        case .sent, nil: return nil
        }
    }

    private func send(_ feedback: Feedback) async {
        isSending = true
        outcome = nil
        let result = await Self.post(feedback)
        isSending = false
        outcome = result
        if result == .sent { message = "" }
    }

    static func post(_ feedback: Feedback) async -> Feedback.Outcome {
        var request = URLRequest(url: AppConfig.feedbackURL, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        guard let body = try? JSONEncoder().encode(feedback) else { return .failed }
        request.httpBody = body
        guard let (_, response) = try? await URLSession.shared.data(for: request) else { return .failed }
        return Feedback.outcome(status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    // MARK: What goes with the message

    static func feedback(_ kind: Feedback.Kind, _ message: String) -> Feedback {
        Feedback(kind: kind, message: message, app: appVersion, os: system, device: deviceModel)
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private static var system: String { "\(UIDevice.current.systemName) \(UIDevice.current.systemVersion)" }

    /// For example "iPhone17,1".
    private static let deviceModel: String = {
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
    }()
}
