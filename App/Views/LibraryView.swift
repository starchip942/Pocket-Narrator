import SwiftUI
import TTSCore
#if os(macOS)
import AppKit
#endif

/// Everything generated so far: play, export, delete.
struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(ClipPlayer.self) private var clips
    @Environment(AppSettings.self) private var settings
    @State private var exporting: GenerationRecord?
    @State private var exportedFile: ExportedFile?
    @State private var exportError: String?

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
                                    .swipeActions(edge: .trailing) {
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
                }
            }
            .confirmationDialog("Export as", isPresented: Binding(get: { exporting != nil }, set: { if !$0 { exporting = nil } }),
                                titleVisibility: .visible, presenting: exporting) { record in
                // The format chosen in Settings comes first.
                let preferred = settings.exportFormat
                ForEach([preferred] + AudioExporter.supportedFormats.filter { $0 != preferred }) { format in
                    let size = AudioExporter.estimatedSize(durationSeconds: record.durationSeconds,
                                                           sampleRate: record.model.sampleRate, format: format)
                    Button("\(format.label), about \(SizeFormatter.string(fromBytes: size))") { export(record, as: format) }
                }
            }
            #if os(iOS)
            .sheet(item: $exportedFile) { file in
                ShareSheet(items: [file.url])
            }
            #endif
            .alert("Couldn't export", isPresented: Binding(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(exportError ?? "") }
        }
    }

    private func row(_ record: GenerationRecord) -> some View {
        let url = library.fileURL(for: record)
        let playing = clips.playingURL == url
        let voiceName = VoiceCatalog.voices(for: record.model).first { $0.id == record.voice }?.name ?? record.voice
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
        Task {
            do {
                let url = try await AudioExporter.export(library.fileURL(for: record), as: format, named: record.title)
                #if os(macOS)
                // Mac: save straight into Downloads and show it in Finder.
                revealInFinder(try Self.copyToDownloads(url))
                #else
                exportedFile = ExportedFile(url: url)
                #endif
            } catch {
                exportError = error.localizedDescription
            }
        }
    }
}

#if os(macOS)
extension LibraryView {
    /// Copies the exported file into Downloads, adding " 2", " 3"… if the name is taken.
    static func copyToDownloads(_ file: URL) throws -> URL {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let base = file.deletingPathExtension().lastPathComponent
        var destination = downloads.appendingPathComponent(file.lastPathComponent)
        var n = 2
        while FileManager.default.fileExists(atPath: destination.path) {
            destination = downloads.appendingPathComponent("\(base) \(n).\(file.pathExtension)")
            n += 1
        }
        try FileManager.default.copyItem(at: file, to: destination)
        return destination
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
#endif

#if os(iOS)
/// The system share sheet (Files, AirDrop, Messages).
struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
