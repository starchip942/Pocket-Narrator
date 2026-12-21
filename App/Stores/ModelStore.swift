import BackgroundAssets
import Foundation
import Observation
#if os(macOS)
import Security
#endif
import System
import TTSCore

/// What's on the device: bundled and downloaded model variants, their sizes, downloads and deletes (spec §8).
@MainActor
@Observable
final class ModelStore {
    enum DownloadState: Equatable {
        case downloading(DownloadProgress)
        case failed(String)
    }

    private(set) var installedIDs: Set<String> = []
    private(set) var downloads: [String: DownloadState] = [:]
    private(set) var device = DeviceInfo.current()
    private var tasks: [String: Task<Void, Never>] = [:]
    /// Where each installed Apple-hosted asset pack keeps its model file (by variant ID).
    private var packDirectories: [String: URL] = [:]
    /// The first check of the asset packs, so the launch warm-up can wait for it.
    private var packCheck: Task<Void, Never>?
    /// Lets Cancel stop an asset-pack download.
    private var packProgress: [String: Progress] = [:]
    /// The latest download try per variant, so a cancelled one that ends late doesn't touch the next one.
    private var attempts: [String: UUID] = [:]

    private let settings: AppSettings

    init(settings: AppSettings) {
        self.settings = settings
        refresh()
    }

    func refresh() {
        device = DeviceInfo.current()
        var ids = Set<String>()
        for variant in ModelCatalog.all where variant.isAvailable {
            if variant.isBundled, bundledDirectory(variant) != nil { ids.insert(variant.id); continue }
            if variant.assetPack != nil {
                if packDirectories[variant.id] != nil { ids.insert(variant.id) }
                continue
            }
            if FileManager.default.fileExists(atPath: Self.completeMarker(variant).path) { ids.insert(variant.id) }
        }
        installedIDs = ids
        packCheck = Task { await refreshPacks() }
    }

    /// Waits for the asset-pack check that `refresh` started (quick: it only looks at the device).
    func waitForPacks() async {
        await packCheck?.value
    }

    /// Background Assets stops the app if it isn't signed with its app group, as in unsigned Mac test builds.
    private static let packsWork: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(task, "com.apple.security.application-groups" as CFString, nil) != nil
        #else
        return true
        #endif
    }()

    /// Which Apple-hosted asset packs are on this device, and where.
    private func refreshPacks() async {
        var found: [String: URL] = [:]
        for variant in ModelCatalog.all where Self.packsWork {
            // url(for:) only finds files of packs that are on this device.
            guard case .appleHosted(_, let file, _) = variant.source,
                  let url = try? await AssetPackManager.shared.url(for: FilePath(file)),
                  FileManager.default.fileExists(atPath: url.path) else { continue }
            found[variant.id] = url.deletingLastPathComponent()
        }
        // Screenshots in the simulator, which has no asset packs: show Kokoro as installed.
        if StoreDemo.isOn, found.isEmpty, let kokoro = ModelCatalog.variant(.kokoro, ModelCatalog.defaultPrecision(for: .kokoro)),
           let bundled = AppPaths.bundledModelDirectory(folderName: "Kokoro") {
            found[kokoro.id] = bundled
        }
        guard found != packDirectories else { return }
        packDirectories = found
        var ids = installedIDs.filter { id in !ModelCatalog.all.contains { $0.id == id && $0.assetPack != nil } }
        ids.formUnion(found.keys)
        installedIDs = ids
    }

    // MARK: - Lookup

    func isInstalled(_ variant: ModelVariant) -> Bool { installedIDs.contains(variant.id) }

    func verdict(for variant: ModelVariant) -> DeviceCapability.Verdict {
        device.verdict(for: variant, alreadyInstalled: isInstalled(variant))
    }

    func memoryFit(for variant: ModelVariant) -> DeviceCapability.MemoryFit {
        device.memoryFit(for: variant)
    }

    /// Where a variant's files are: the app bundle, or Application Support for downloads.
    func directory(for variant: ModelVariant) -> URL? {
        if variant.isBundled, let bundled = bundledDirectory(variant) { return bundled }
        if variant.assetPack != nil { return packDirectories[variant.id] }
        return isInstalled(variant) ? AppPaths.modelDirectory(for: variant) : nil
    }

    /// The variant to run now: the user's precision if installed and runnable here, else the best installed one.
    func variantToRun(_ model: ModelID) -> ModelVariant? {
        guard let precision = device.effectivePrecision(
            for: model, preferred: settings.precision(for: model), installed: installedIDs
        ) else { return nil }
        guard let variant = ModelCatalog.variant(model, precision), directory(for: variant) != nil else { return nil }
        return variant
    }

    /// The version the Voices tab offers: the chosen quality if this device can run it, otherwise the best one that
    /// fits (so someone whose quality setting is too big for this device still gets a Download button).
    func variantToShow(_ model: ModelID) -> ModelVariant? {
        let preferred = ModelCatalog.variant(model, settings.precision(for: model))
        func usable(_ v: ModelVariant) -> Bool { v.isAvailable && device.memoryFit(for: v) != .tooLarge }
        if let preferred, usable(preferred) { return preferred }
        for precision in [ModelCatalog.defaultPrecision(for: model), .fp16, .int8, .fp32] {
            if let v = ModelCatalog.variant(model, precision), usable(v) { return v }
        }
        return preferred ?? ModelCatalog.variants(for: model).first
    }

    /// Size on disk of an installed variant (bundled ones count toward the app size, shown separately).
    func sizeOnDisk(_ variant: ModelVariant) -> Int64 {
        guard let dir = directory(for: variant) else { return 0 }
        return Self.folderSize(dir)
    }

    var totalDownloadedBytes: Int64 {
        ModelCatalog.all.filter { !$0.isBundled && isInstalled($0) }.reduce(0) { $0 + sizeOnDisk($1) }
    }

    // MARK: - Download / delete

    func download(_ variant: ModelVariant) {
        if let pack = variant.assetPack {
            downloadPack(pack, variant)
            return
        }
        guard !isInstalled(variant),
              tasks[variant.id] == nil,
              let source = RemoteSource.forVariant(variant) else { return }
        downloads[variant.id] = .downloading(DownloadProgress(totalBytes: variant.downloadBytes))
        let wifiOnly = settings.wifiOnlyDownloads
        tasks[variant.id] = Task {
            do {
                let files = try await DownloadManager.shared.listFiles(source)
                let dir = AppPaths.modelDirectory(for: variant)
                try await DownloadManager.shared.download(files, into: dir, wifiOnly: wifiOnly) { progress in
                    Task { @MainActor in
                        if case .downloading = self.downloads[variant.id] {
                            self.downloads[variant.id] = .downloading(progress)
                        }
                    }
                }
                try Data().write(to: Self.completeMarker(variant))
                downloads[variant.id] = nil
            } catch {
                // Cancel/Delete already cleaned up; URLSession reports it as URLError(.cancelled), not CancellationError.
                if Task.isCancelled { refresh(); return }
                downloads[variant.id] = .failed(error.localizedDescription)
            }
            tasks[variant.id] = nil
            refresh()
        }
    }

    /// Asks the system for an Apple-hosted asset pack (it downloads from Apple, also in the background).
    private func downloadPack(_ pack: String, _ variant: ModelVariant) {
        guard Self.packsWork, !isInstalled(variant), tasks[variant.id] == nil else { return }
        let id = variant.id, total = variant.downloadBytes, attempt = UUID()
        attempts[id] = attempt
        downloads[id] = .downloading(DownloadProgress(totalBytes: total))
        tasks[id] = Task {
            let watcher = Task {
                for await update in await AssetPackManager.shared.statusUpdates(forAssetPackWithID: pack) {
                    if case .downloading(_, let progress) = update {
                        let done = Int64(Double(total) * min(1, max(0, progress.fractionCompleted)))
                        await MainActor.run {
                            guard self.attempts[id] == attempt else { return }
                            self.packProgress[id] = progress
                            if case .downloading = self.downloads[id] {
                                self.downloads[id] = .downloading(DownloadProgress(totalBytes: total, completedBytes: done))
                            }
                        }
                    }
                }
            }
            var problem: String?
            do {
                let assetPack = try await AssetPackManager.shared.assetPack(withID: pack)
                try await AssetPackManager.shared.ensureLocalAvailability(of: assetPack)
            } catch {
                if !Task.isCancelled, (error as NSError).code != NSUserCancelledError { problem = error.localizedDescription }
            }
            watcher.cancel()
            guard attempts[id] == attempt else { refresh(); return }
            downloads[id] = problem.map { DownloadState.failed($0) }
            packProgress[id] = nil
            tasks[id] = nil
            refresh()
        }
    }

    func cancelDownload(_ variant: ModelVariant) {
        attempts[variant.id] = nil
        packProgress[variant.id]?.cancel()
        packProgress[variant.id] = nil
        tasks[variant.id]?.cancel()
        tasks[variant.id] = nil
        downloads[variant.id] = nil
    }

    func clearError(_ variant: ModelVariant) {
        if case .failed = downloads[variant.id] { downloads[variant.id] = nil }
    }

    /// Deleting never affects a purchase: the user can download again for free (spec §8).
    func delete(_ variant: ModelVariant) {
        guard !variant.isBundled else { return }
        cancelDownload(variant)
        if let pack = variant.assetPack {
            packDirectories[variant.id] = nil
            installedIDs.remove(variant.id)
            Task {
                try? await AssetPackManager.shared.remove(assetPackWithID: pack)
                refresh()
            }
            return
        }
        try? FileManager.default.removeItem(at: AppPaths.modelDirectory(for: variant))
        refresh()
    }

    // MARK: - Helpers

    private func bundledDirectory(_ variant: ModelVariant) -> URL? {
        guard case .bundled(let folder) = variant.source else { return nil }
        return AppPaths.bundledModelDirectory(folderName: folder)
    }

    private static func completeMarker(_ variant: ModelVariant) -> URL {
        AppPaths.modelDirectory(for: variant).appendingPathComponent(".complete")
    }

    nonisolated static func folderSize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey, .fileSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in enumerator {
            let values = try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey, .fileSizeKey])
            total += Int64(values?.totalFileAllocatedSize ?? values?.fileSize ?? 0)
        }
        return total
    }
}
