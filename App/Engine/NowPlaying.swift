import Foundation
import MediaPlayer

/// Lock screen and Control Center: shows what's playing and handles play/pause/stop there and on headphones.
/// Whoever is playing (a reading, or a Library recording) takes it over with `show`, and releases it with `clear`.
@MainActor
final class NowPlaying {
    static let shared = NowPlaying()

    private var owner: ObjectIdentifier?
    private var isPlaying = false
    private var toggle: (() -> Void)?
    private var stop: (() -> Void)?
    private var registered = false

    func show(owner: AnyObject, title: String, artist: String, isPlaying: Bool,
              duration: TimeInterval? = nil, elapsed: TimeInterval? = nil,
              toggle: @escaping () -> Void, stop: @escaping () -> Void) {
        registerCommands()
        self.owner = ObjectIdentifier(owner)
        self.isPlaying = isPlaying
        self.toggle = toggle
        self.stop = stop
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyArtist: artist,
            MPMediaItemPropertyAlbumTitle: AppConfig.appName,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let duration { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let elapsed { info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    func clear(owner: AnyObject) {
        guard self.owner == ObjectIdentifier(owner) else { return }
        self.owner = nil
        toggle = nil
        stop = nil
        isPlaying = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func registerCommands() {
        guard !registered else { return }
        registered = true
        let center = MPRemoteCommandCenter.shared()
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.run { $0.toggle?() } ?? .commandFailed }
        }
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.run { if !$0.isPlaying { $0.toggle?() } } ?? .commandFailed }
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.run { if $0.isPlaying { $0.toggle?() } } ?? .commandFailed }
        }
        center.stopCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.run { $0.stop?() } ?? .commandFailed }
        }
        for command in [center.nextTrackCommand, center.previousTrackCommand, center.skipForwardCommand,
                        center.skipBackwardCommand, center.changePlaybackPositionCommand] {
            command.isEnabled = false
        }
    }

    private func run(_ action: (NowPlaying) -> Void) -> MPRemoteCommandHandlerStatus {
        guard owner != nil else { return .noActionableNowPlayingItem }
        action(self)
        return .success
    }
}
