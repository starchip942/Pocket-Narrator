import SwiftUI
import TTSCore

/// Everything generated so far: play, export, delete.
struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(ClipPlayer.self) private var clips
    @Environment(AppSettings.self) private var settings
    @State private var exporting: GenerationRecord?
    @State private var exportedFile: ExportedFile?
    @State private var exportError: String?
    /// An hour of audio takes a while to convert.
    @State private var converting: Task<Void, Never>?

    struct ExportedFile: Identifiable {
        let url: URL
        var id: URL { url }
    }

    var body: some View {
        StarryScreen(title: "Library") {
            Group {
                if library.records.isEmpty {
                    ContentUnavailableView {
                        Label("No recordings", systemImage: "waveform")
                    } description: {
                        Text("Audio you generate is saved here.")
                    }
                } else {
                    List {
                        Section {
                            ForEach(library.records) { record in
                                row(record)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                        Button(role: .destructive) { delete(record) } label: { Label("Delete", systemImage: "trash") }
                                        Button { exporting = record } label: { Label("Export", systemImage: "square.and.arrow.up") }
                                            .tint(.gray)
                                    }
                                    .contextMenu {
                                        Button { exporting = record } label: { Label("Export", systemImage: "square.and.arrow.up") }
                                        Button(role: .destructive) { delete(record) } label: { Label("Delete", systemImage: "trash") }
                                    }
                            }
                        } footer: {
                            Text("\(library.records.count) \(library.records.count == 1 ? "recording" : "recordings"), \(SizeFormatter.string(fromBytes: library.totalBytes))")
                                .monospacedDigit()
                        }
                        .skyRow()
                    }
                    .scrollContentBackground(.hidden)
                    .readableWidth()
                }
            }
            .task { if StoreDemo.exportsFirst, await StoreDemo.settled() { exporting = library.records.first } }
            .confirmationDialog("Export as", isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                                titleVisibility: .visible, presenting: exporting) { record in
                // The format chosen in Settings comes first.
                let preferred = settings.exportFormat
                ForEach([preferred] + AudioExporter.supportedFormats.filter { $0 != preferred }) { format in
                    let size = AudioExporter.estimatedSize(durationSeconds: record.durationSeconds,
                                                           sampleRate: settings.exportSampleRate.rawValue, format: format)
                    Button("\(format.label), about \(SizeFormatter.string(fromBytes: size))") { export(record, as: format) }
                }
            }
            .overlay(alignment: .bottom) {
                if converting != nil {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text("Preparing the file")
                        Button("Cancel") { converting?.cancel(); converting = nil }
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .background(Theme.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(Theme.separator, lineWidth: 1) }
                    .padding(.bottom, 16)
                }
            }
            .sheet(item: $exportedFile, onDismiss: AudioExporter.removeOldSoon) { file in
                ShareSheet(items: [file.url])
            }
            .alert("Couldn't export", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(exportError ?? "") }
        }
    }

    private func row(_ record: GenerationRecord) -> some View {
        let url = library.fileURL(for: record)
        let playing = clips.playingURL == url
        let voiceID = VoiceCatalog.current(record.voice, for: record.model)
        let voiceName = VoiceCatalog.voices(for: record.model).first { $0.id == voiceID }?.name ?? record.voice
        return Button {
            clips.toggle(url, title: record.title, artist: voiceName)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: playing ? "stop.fill" : "play.fill")
                    .font(.footnote)
                    .foregroundStyle(playing ? Theme.onAccent : Theme.primaryText)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(playing ? Theme.accent : Theme.separator))
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 3) {
                    Text(record.title).lineLimit(2).foregroundStyle(Theme.primaryText)
                    Text(subtitle(record, voiceName: voiceName))
                        .font(.caption).monospacedDigit().foregroundStyle(Theme.secondaryText)
                }
            }
            .padding(.vertical, 2)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(record.title), \(voiceName), \(GenerationRecord.formatDuration(record.durationSeconds))")
        .accessibilityHint(playing ? "Stops playback" : "Plays the recording")
    }

    private func subtitle(_ record: GenerationRecord, voiceName: String) -> String {
        var parts = [GenerationRecord.formatDuration(record.durationSeconds), voiceName,
                     record.createdAt.formatted(.relative(presentation: .named))]
        if !record.isComplete { parts.append("Stopped early") }
        return parts.joined(separator: " · ")
    }

    private func delete(_ record: GenerationRecord) {
        if clips.playingURL == library.fileURL(for: record) { clips.stop() }
        library.delete(record)
    }

    private func export(_ record: GenerationRecord, as format: ExportFormat) {
        guard converting == nil else { return } // two at once could write the same file
        converting = Task {
            do {
                let url = try await AudioExporter.export(library.fileURL(for: record), as: format,
                                                         sampleRate: settings.exportSampleRate, named: record.title)
                guard !Task.isCancelled else { return }
                exportedFile = ExportedFile(url: url)
            } catch {
                guard !Task.isCancelled else { return }
                exportError = error.localizedDescription
            }
            converting = nil
        }
    }
}


/// The system share sheet (Files, AirDrop, Messages).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
