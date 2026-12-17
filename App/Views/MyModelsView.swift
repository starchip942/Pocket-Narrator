import SwiftUI
import TTSCore

/// Installed models: size on disk, lock status, delete (spec §8 "My Models").
struct MyModelsView: View {
    @Environment(ModelStore.self) private var models
    @Environment(ProStore.self) private var pro
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library
    @State private var confirmDelete: ModelVariant?

    private var installed: [ModelVariant] {
        ModelCatalog.all.filter { models.isInstalled($0) }
    }

    var body: some View {
        ZStack {
            StarfieldView()
            List {
                Section {
                    ForEach(installed) { variant in
                        row(variant)
                    }
                    if installed.isEmpty {
                        Text("No downloaded models.").foregroundStyle(Theme.secondaryText)
                    }
                } header: {
                    Text("On this device")
                } footer: {
                    Text("Deleting a Pro model doesn't affect your purchase. You can download it again at no cost.")
                }
                .skyRow()

                Section("Storage") {
                    LabeledContent("Downloaded models", value: SizeFormatter.string(fromBytes: models.totalDownloadedBytes))
                    LabeledContent("Kokoro (included)",
                                   value: SizeFormatter.string(fromBytes: ModelCatalog.variants(for: .kokoro).first(where: \.isBundled)?.downloadBytes ?? 0))
                    LabeledContent("Library", value: SizeFormatter.string(fromBytes: library.totalBytes))
                    LabeledContent("Available", value: SizeFormatter.string(fromBytes: models.device.freeDiskBytes))
                }
                .monospacedDigit()
                .skyRow()
            }
            .scrollContentBackground(.hidden)
        }
        .navigationTitle("Downloaded Models")
        .onAppear { models.refresh() }
        .confirmationDialog("Delete this model?", isPresented: Binding(get: { confirmDelete != nil }, set: { if !$0 { confirmDelete = nil } }),
                            titleVisibility: .visible, presenting: confirmDelete) { variant in
            Button("Delete \(SizeFormatter.string(fromBytes: models.sizeOnDisk(variant)))", role: .destructive) {
                models.delete(variant)
            }
        }
    }

    private func row(_ variant: ModelVariant) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(variant.model.displayName)
                    Text(variant.precision.shortLabel).font(.caption).foregroundStyle(Theme.secondaryText)
                }
                Text(status(variant)).font(.caption).foregroundStyle(statusColor(variant))
            }
            Spacer()
            Text(SizeFormatter.string(fromBytes: variant.isBundled ? variant.downloadBytes : models.sizeOnDisk(variant)))
                .font(.footnote).foregroundStyle(Theme.secondaryText)
            if !variant.isBundled {
                Button(role: .destructive) { confirmDelete = variant } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Delete \(variant.model.displayName)")
            }
        }
    }

    private func status(_ variant: ModelVariant) -> String {
        if variant.isBundled { return "Included with the app" }
        if variant.model.tier == .free { return "Free" }
        if pro.ownsPro { return "Pro" }
        let credits = settings.trialCredits[variant.model] ?? 0
        return credits > 0 ? "Locked, \(credits) \(credits == 1 ? "try" : "tries") left" : "Locked, needs Pro"
    }

    private func statusColor(_ variant: ModelVariant) -> Color {
        variant.model.tier == .pro && !pro.ownsPro ? Theme.warning : Theme.secondaryText
    }
}
