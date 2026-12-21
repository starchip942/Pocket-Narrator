import Foundation
import os
import TTSCore

/// Reads this device's memory and storage into the cross-platform `DeviceCapability` (spec §4).
enum DeviceInfo {
    static func current() -> DeviceCapability {
        DeviceCapability(
            physicalMemoryBytes: Int64(ProcessInfo.processInfo.physicalMemory),
            availableMemoryBytes: availableMemoryBytes(),
            freeDiskBytes: freeDiskBytes()
        )
    }

    static func freeDiskBytes() -> Int64 {
        let url = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? 0
    }

    /// True on a Mac (the native Mac app, or the iPad app on a Mac).
    static var isMac: Bool { Platform.isMac }

    /// Memory this app can still use now. iOS reports it directly; a Mac has no per-app limit, so count the
    /// memory that's free or can be freed (inactive and purgeable pages).
    static func availableMemoryBytes() -> Int64 {
        #if os(iOS)
        return Int64(os_proc_available_memory())
        #else
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return Int64(ProcessInfo.processInfo.physicalMemory / 2) }
        let page = Int64(vm_kernel_page_size)
        return (Int64(stats.free_count) + Int64(stats.inactive_count) + Int64(stats.purgeable_count)) * page
        #endif
    }

    /// Phones get hot on long jobs; we slow down rather than stop.
    static var isOverheating: Bool {
        let state = ProcessInfo.processInfo.thermalState
        return state == .serious || state == .critical
    }
}

/// Where downloaded models and generated audio live.
enum AppPaths {
    static var applicationSupport: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Downloaded model files: Application Support/Models/<variant id>/
    static func modelDirectory(for variant: ModelVariant) -> URL {
        let url = applicationSupport.appendingPathComponent("Models", isDirectory: true)
            .appendingPathComponent(variant.id, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true // big re-downloadable files don't belong in iCloud backups
        var mutable = url
        try? mutable.setResourceValues(values)
        return url
    }

    /// Bundled model folder inside the app (BundledModels/<folderName>), if it was fetched before the build.
    /// Looks in the app itself, then in resource bundles inside it (where Swift Playgrounds builds put them).
    static func bundledModelDirectory(folderName: String) -> URL? {
        guard let main = Bundle.main.resourceURL else { return nil }
        var roots = [main]
        if let items = try? FileManager.default.contentsOfDirectory(at: main, includingPropertiesForKeys: nil) {
            roots += items.filter { $0.pathExtension == "bundle" }
        }
        for root in roots {
            let base = root.appendingPathComponent("BundledModels", isDirectory: true)
                .appendingPathComponent(folderName, isDirectory: true)
            if FileManager.default.fileExists(atPath: base.appendingPathComponent("vocab_index.json").path) {
                return base
            }
        }
        return nil
    }

    /// Finished audio: Library/Generations/<id>.caf
    static var generations: URL {
        let url = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Generations", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        // Lossless audio is ~345 MB per hour: keep it out of iCloud backups (users export what they want to keep).
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
        return url
    }

    /// Imported models (Pro): Application Support/Imported/<id>/ with a manifest.json. Kept out of backups:
    /// they can be imported again.
    static var imports: URL {
        let url = applicationSupport.appendingPathComponent("Imported", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
        return url
    }

    /// The English lexicon Piper voices read with (downloaded once, with the first Piper import).
    static var sharedLexicon: URL { imports.appendingPathComponent("lexicon-en-us.txt") }

    /// What the person typed or recorded: Application Support/Private/. The app and the privacy policy promise it stays
    /// on this device, so it's kept out of iCloud and computer backups.
    static let privateData: URL = {
        let fm = FileManager.default
        let url = applicationSupport.appendingPathComponent("Private", isDirectory: true)
        try? fm.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
        // Older versions kept these one level up, where backups include them.
        for name in ["Draft.txt", "Queue.json", "CustomVoices.json", "VoiceRecordings"] {
            let old = applicationSupport.appendingPathComponent(name), new = url.appendingPathComponent(name)
            if fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) { try? fm.moveItem(at: old, to: new) }
        }
        return url
    }()

    static var draft: URL { privateData.appendingPathComponent("Draft.txt") }
    static var queue: URL { privateData.appendingPathComponent("Queue.json") }
    /// Custom voices made from recordings, and the recordings themselves (VoxCPM2 speaks from them).
    static var customVoices: URL { privateData.appendingPathComponent("CustomVoices.json") }
    static var voiceRecordings: URL { privateData.appendingPathComponent("VoiceRecordings", isDirectory: true) }
}
