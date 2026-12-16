import AVFoundation
import Foundation
import Observation
import TTSCore

/// Past generations (spec §10 "Library"): list, replay, export, delete.
@MainActor
@Observable
final class LibraryStore {
    private(set) var index = LibraryIndex()

    private var indexURL: URL { AppPaths.generations.appendingPathComponent("index.json") }

    init() {
        if let data = try? Data(contentsOf: indexURL), let loaded = try? LibraryIndex.decode(data) {
            // Drop entries whose audio file is gone.
            index = LibraryIndex(records: loaded.records.filter {
                FileManager.default.fileExists(atPath: fileURL(for: $0).path)
            })
        }
        removeOrphans()
    }

    /// Audio left by a reading that never finished saving (the app was closed mid-way): not in the Library,
    /// so nobody could see or delete it. Nothing is being written at launch, so it's safe to remove.
    private func removeOrphans() {
        let known = Set(index.records.map(\.fileName))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: AppPaths.generations.path)) ?? []
        for name in files where name.hasSuffix(".caf") && !known.contains(name) {
            try? FileManager.default.removeItem(at: AppPaths.generations.appendingPathComponent(name))
        }
        // Exported copies from last time (already shared or saved; the originals stay in the Library).
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("Exports"))
    }

    var records: [GenerationRecord] { index.sorted }

    func fileURL(for record: GenerationRecord) -> URL {
        AppPaths.generations.appendingPathComponent(record.fileName)
    }

    func save(_ record: GenerationRecord) {
        index.upsert(record)
        persist()
    }

    func delete(_ record: GenerationRecord) {
        try? FileManager.default.removeItem(at: fileURL(for: record))
        index.remove(id: record.id)
        persist()
    }

    var totalBytes: Int64 {
        records.reduce(0) { total, record in
            let size = (try? FileManager.default.attributesOfItem(atPath: fileURL(for: record).path))?[.size] as? Int64
            return total + (size ?? 0)
        }
    }

    private func persist() {
        if let data = try? index.encoded() {
            try? data.write(to: indexURL, options: .atomic)
        }
    }
}

/// Plays finished files from the Library and the bundled sample clips. Library recordings also show on the lock
/// screen (title and voice), where they can be paused, resumed and stopped.
@MainActor
@Observable
final class ClipPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playingURL: URL?
    private(set) var isPaused = false
    private var player: AVAudioPlayer?
    @ObservationIgnored private var lockScreen: (title: String, artist: String)?

    /// `title`/`artist`: show it on the lock screen (Library recordings). Samples pass nothing.
    func toggle(_ url: URL, title: String? = nil, artist: String? = nil) {
        if playingURL == url { stop(); return }
        stop()
        do {
            #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            p.play()
            player = p
            playingURL = url
            isPaused = false
            lockScreen = title.map { ($0, artist ?? "") }
            updateLockScreen()
        } catch {
            playingURL = nil
        }
    }

    func togglePause() {
        guard let player else { return }
        if player.isPlaying { player.pause(); isPaused = true } else { player.play(); isPaused = false }
        updateLockScreen()
    }

    func stop() {
        player?.stop()
        player = nil
        playingURL = nil
        isPaused = false
        lockScreen = nil
        NowPlaying.shared.clear(owner: self)
    }

    private func updateLockScreen() {
        guard let lockScreen, let player else { return }
        NowPlaying.shared.show(owner: self, title: lockScreen.title, artist: lockScreen.artist, isPlaying: player.isPlaying,
                               duration: player.duration, elapsed: player.currentTime,
                               toggle: { [weak self] in self?.togglePause() },
                               stop: { [weak self] in self?.stop() })
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let finished = ObjectIdentifier(player)
        Task { @MainActor in
            // Only if it's still the current clip (another one may have started meanwhile).
            if let current = self.player, ObjectIdentifier(current) == finished { self.stop() }
        }
    }
}
