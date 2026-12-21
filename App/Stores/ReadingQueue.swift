import Foundation
import Observation
import TTSCore

/// Pro: texts waiting to be read, one after another, each with the voice chosen when it was added.
/// Queued readings are saved to the Library without playing. Kept on disk, so a closed app picks up where it left.
@MainActor
@Observable
final class ReadingQueue {
    struct Item: Codable, Identifiable, Equatable {
        var id = UUID()
        var text: String
        var title: String
        /// Built-in model and voice, or an imported model's ID (then `model`/`voice` are unused).
        var model: ModelID
        var voice: String?
        var importID: String?
        /// Shown in the list ("Nora", "Kokoro").
        var voiceLabel: String
    }

    /// Everything in the queue, including the one being read now (it stays here until it's done, so it survives
    /// the app being closed mid-way).
    private(set) var items: [Item] = []
    /// The item being read now, if any.
    private(set) var runningID: Item.ID?

    /// The ones still waiting (not the one being read now).
    var waiting: [Item] { items.filter { $0.id != runningID } }
    /// Stopping a reading pauses the queue; adding a text or tapping Resume starts it again.
    var isPaused = false

    private var url: URL { AppPaths.queue }

    init() {
        if let data = try? Data(contentsOf: url), let saved = (try? JSONDecoder().decode([Lossy<Item>].self, from: data))?.compactMap(\.value) {
            items = saved
            isPaused = !saved.isEmpty // don't start reading the moment the app opens
        }
    }

    func add(_ item: Item) {
        items.append(item)
        save()
    }

    func remove(_ id: Item.ID) {
        items.removeAll { $0.id == id }
        save()
    }

    /// Removes everything waiting (the one being read now carries on).
    func clear() {
        items = items.filter { $0.id == runningID }
        isPaused = false
        save()
    }

    /// Marks the next waiting item as being read and returns it. It's removed by `finishRunning`.
    func startNext() -> Item? {
        guard runningID == nil, let item = waiting.first else { return nil }
        runningID = item.id
        return item
    }

    /// The running item couldn't be read: it waits at its place in the queue again.
    func putBack() { runningID = nil }

    /// The running item is done (finished, or stopped by the person).
    func finishRunning() {
        guard let id = runningID else { return }
        runningID = nil
        items.removeAll { $0.id == id }
        save()
    }

    private func save() {
        SafeFile.keepIfUnreadable(url, as: [Lossy<Item>].self)
        if let data = try? JSONEncoder().encode(items) { try? data.write(to: url, options: .atomic) }
    }
}
