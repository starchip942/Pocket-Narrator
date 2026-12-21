import SwiftUI

/// Black sky with a sparse star field that drifts very slowly to the left, nearer (bigger) stars a little faster.
/// A handful of stars also twinkle while speech is playing. The drift pauses when the tab is hidden or the app is
/// in the background, and there is no motion at all with Reduce Motion on.
struct StarfieldView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.starfieldActive) private var isActive
    @Environment(ClipPlayer.self) private var clips

    private struct Star {
        let x: CGFloat, y: CGFloat, size: CGFloat, opacity: Double, phase: Double
    }

    private static let stillStars = makeStars(count: 120, seed: 7)
    private static let twinklingStars = makeStars(count: 10, seed: 99)
    /// Points per second for the smallest stars; the biggest move about twice as fast.
    private static let baseSpeed: CGFloat = 1.6
    /// Fixed start, so the sky looks the same each time the app opens and then moves on from there.
    private static let epoch = Date()

    private var paused: Bool { reduceMotion || !isActive || scenePhase != .active }

    var body: some View {
        ZStack {
            Theme.background
            TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: paused)) { timeline in
                let t = timeline.date.timeIntervalSince(Self.epoch)
                let twinkle = clips.playingURL != nil && !clips.isPaused && !reduceMotion
                Canvas { context, size in
                    for star in Self.stillStars {
                        draw(star, opacity: star.opacity, elapsed: t, in: &context, size: size)
                    }
                    if twinkle {
                        for star in Self.twinklingStars {
                            let wave = (sin(t * (0.8 + star.phase * 0.5) + star.phase * 6.28) + 1) / 2
                            draw(star, opacity: 0.12 + 0.6 * wave, elapsed: t, in: &context, size: size)
                        }
                    }
                }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func draw(_ star: Star, opacity: Double, elapsed: TimeInterval, in context: inout GraphicsContext, size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let speed = Self.baseSpeed * (1 + (star.size - 0.8))   // 1.6 to 3.2 pt/s
        let travelled = CGFloat(elapsed) * speed
        let x = (star.x * size.width - travelled).truncatingRemainder(dividingBy: size.width)
        let y = (star.y * size.height - travelled * 0.12).truncatingRemainder(dividingBy: size.height)
        let rect = CGRect(x: x < 0 ? x + size.width : x, y: y < 0 ? y + size.height : y,
                          width: star.size, height: star.size)
        context.fill(Path(ellipseIn: rect), with: .color(.white.opacity(opacity)))
    }

    private static func makeStars(count: Int, seed: UInt64) -> [Star] {
        var rng = SeededGenerator(seed: seed)
        return (0..<count).map { _ in
            Star(x: .random(in: 0...1, using: &rng), y: .random(in: 0...1, using: &rng),
                 size: .random(in: 0.8...1.8, using: &rng), opacity: .random(in: 0.15...0.7, using: &rng),
                 phase: .random(in: 0...1, using: &rng))
        }
    }
}

/// False for tabs that aren't on screen, so their star fields stop drawing.
private struct StarfieldActiveKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var starfieldActive: Bool {
        get { self[StarfieldActiveKey.self] }
        set { self[StarfieldActiveKey.self] = newValue }
    }
}

/// Small deterministic random generator (SplitMix64), so the sky is the same on every launch.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
