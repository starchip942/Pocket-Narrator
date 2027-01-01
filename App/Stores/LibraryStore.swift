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

    /// False while the saved list exists but can't be read yet (a locked device). Nothing is deleted or replaced then.
    private var loaded = false

    init() {
        load()
        if loaded { tidyUp() }
        // Exported copies from last time (already shared or saved; the originals stay in the Library).
        try? FileManager.default.removeItem(at: FileManager.default.temporaryDirectory.appendingPathComponent("Exports"))
    }

    private func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { loaded = true; return }
        guard let data = try? Data(contentsOf: indexURL) else { return }
        if let saved = try? LibraryIndex.decode(data) {
            // Drop entries whose audio file is gone; keep anything made since the app opened.
            let made = Set(index.records.map(\.id))
            index.records += saved.records.filter {
                !made.contains($0.id) && FileManager.default.fileExists(atPath: fileURL(for: $0).path)
            }
        } else {
            // Damaged: keep a copy. tidyUp puts the recordings back in the list.
            let copy = indexURL.appendingPathExtension("unreadable")
            try? FileManager.default.removeItem(at: copy)
            try? FileManager.default.copyItem(at: indexURL, to: copy)
        }
        loaded = true
    }

    /// Audio files that aren't in the list. One that was still being made when the app closed (its marker
    /// is there, see `begin`) is kept up to where it got, marked as stopped early. Any other is a finished recording whose entry was lost, so it goes back in the Library.
    private func tidyUp() {
        let fm = FileManager.default
        let known = Set(index.records.map(\.fileName))
        let names = (try? fm.contentsOfDirectory(atPath: AppPaths.generations.path)) ?? []
        var recovered = false
        for name in names where name.hasSuffix(".caf") && !known.contains(name) {
            let url = AppPaths.generations.appendingPathComponent(name)
            if fm.fileExists(atPath: marker(name).path) {
                if let record = unfinished(name) {
                    index.upsert(record)
                    recovered = true
                } else {
                    try? fm.removeItem(at: url)
                }
            } else if let audio = try? AVAudioFile(forReading: url), audio.length > 0 {
                let made = (try? fm.attributesOfItem(atPath: url.path))?[.creationDate] as? Date
                index.upsert(GenerationRecord(createdAt: made ?? Date(), model: .kokoro, voice: "Unknown voice", precision: .fp32,
                                              fileName: name, characterCount: 0,
                                              durationSeconds: Double(audio.length) / audio.processingFormat.sampleRate,
                                              title: "Recovered recording", isComplete: true))
                recovered = true
            }
        }
        if recovered { persist() }
        for name in names where name.hasSuffix(Self.markerSuffix) { try? fm.removeItem(at: AppPaths.generations.appendingPathComponent(name)) }
    }

    /// What was made of a reading before iOS closed the app. Nil if it's too short to keep.
    private func unfinished(_ name: String) -> GenerationRecord? {
        guard let data = try? Data(contentsOf: marker(name)), var record = try? JSONDecoder().decode(GenerationRecord.self, from: data),
              let seconds = CAFRepair.close(AppPaths.generations.appendingPathComponent(name)), seconds >= 1 else { return nil }
        record.durationSeconds = seconds
        record.isComplete = false
        return record
    }

    private static let markerSuffix = ".making"
    private func marker(_ fileName: String) -> URL { AppPaths.generations.appendingPathComponent(fileName + Self.markerSuffix) }

    /// Call before writing a new recording: marks the file as unfinished until `save` or `discard`, and notes what it is.
    func begin(_ record: GenerationRecord) {
        FileManager.default.createFile(atPath: marker(record.fileName).path, contents: try? JSONEncoder().encode(record))
    }

    /// Nothing was made.
    func discard(_ fileName: String) {
        try? FileManager.default.removeItem(at: AppPaths.generations.appendingPathComponent(fileName))
        try? FileManager.default.removeItem(at: marker(fileName))
    }

    var records: [GenerationRecord] { index.sorted }

    func fileURL(for record: GenerationRecord) -> URL {
        AppPaths.generations.appendingPathComponent(record.fileName)
    }

    /// A complete reading already made from exactly this, with its audio still here.
    func finished(recipe: String) -> GenerationRecord? {
        guard let record = index.finished(recipe: recipe),
              FileManager.default.fileExists(atPath: fileURL(for: record).path) else { return nil }
        return record
    }

    func save(_ record: GenerationRecord) {
        if !loaded { load() }
        index.upsert(record)
        persist()
        // Without its marker the audio is safe even if the list couldn't be written (full disk): see tidyUp.
        try? FileManager.default.removeItem(at: marker(record.fileName))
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
        guard loaded else { return } // don't replace a list that couldn't be read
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
    /// True while a voice recording needs the audio session.
    @ObservationIgnored var sessionInUse: () -> Bool = { false }
    /// Paused by a phone call or another app, not by the person.
    @ObservationIgnored private var interrupted = false

    override init() {
        super.init()
        let center = NotificationCenter.default
        center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let type = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in self?.interruption(began: type == AVAudioSession.InterruptionType.began.rawValue, options: options) }
        }
        // iOS restarted its audio system: the player is dead, so let go of it instead of showing that it plays.
        center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.stop() }
        }
        // Headphones unplugged or switched off: pause, don't carry on through the speaker.
        center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue else { return }
            Task { @MainActor in
                guard let self, self.player != nil, !self.isPaused else { return }
                self.togglePause()
            }
        }
    }

    private func interruption(began: Bool, options: UInt) {
        guard let player else { return }
        if began {
            guard !isPaused else { return }
            interrupted = true
            player.pause()
            isPaused = true
        } else if interrupted {
            interrupted = false
            guard AVAudioSession.InterruptionOptions(rawValue: options).contains(.shouldResume) else { return }
            try? AVAudioSession.sharedInstance().setActive(true)
            isPaused = !player.play()
        }
        updateLockScreen()
    }

    /// `title`/`artist`: show it on the lock screen (Library recordings). Samples pass nothing.
    func toggle(_ url: URL, title: String? = nil, artist: String? = nil) {
        if playingURL == url { stop(); return }
        stop()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
            try AVAudioSession.sharedInstance().setActive(true)
            let p = try AVAudioPlayer(contentsOf: url)
            p.delegate = self
            guard p.play() else { return }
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
        interrupted = false
        if isPaused {
            try? AVAudioSession.sharedInstance().setActive(true)
            isPaused = !player.play() // can't during a phone call
        } else {
            player.pause()
            isPaused = true
        }
        updateLockScreen()
    }

    /// Plays it, or carries on if it's the one paused. Unlike `toggle`, never stops it.
    func play(_ url: URL, title: String, artist: String) {
        if playingURL != url { toggle(url, title: title, artist: artist) } else if isPaused { togglePause() }
    }

    /// Stops a voice sample; a Library recording or a finished reading plays on.
    func stopSample() { if lockScreen == nil { stop() } }

    func stop() {
        guard player != nil else { return }
        player?.stop()
        player = nil
        interrupted = false
        playingURL = nil
        isPaused = false
        lockScreen = nil
        NowPlaying.shared.clear(owner: self)
        // Hands the audio back, so music that was interrupted can carry on.
        if !sessionInUse() { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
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
