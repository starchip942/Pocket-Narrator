import Foundation
import XCTest
@testable import TTSCore

final class AccessTests: XCTestCase {
    func testKokoroIsFreeUpTo5000Characters() {
        let policy = AccessPolicy(ownsPro: false)
        XCTAssertEqual(policy.decision(for: .kokoro, characterCount: 5_000), .allowed)
        XCTAssertEqual(policy.decision(for: .kokoro, characterCount: 5_001), .freeTextTooLong(characterLimit: 5_000))
        XCTAssertTrue(policy.canUse(.kokoro))
        XCTAssertEqual(policy.characterLimit(for: .kokoro), 5_000)
    }

    func testAnAdOpensOnlyTheTextItWasWatchedFor() {
        let policy = AccessPolicy(ownsPro: false, longTextPass: "chapter 1")
        XCTAssertEqual(policy.decision(for: .kokoro, characterCount: 20_000, fingerprint: "chapter 1"), .allowed)
        XCTAssertEqual(policy.decision(for: .kokoro, characterCount: 20_000, fingerprint: "chapter 2"),
                       .freeTextTooLong(characterLimit: 5_000))
        XCTAssertEqual(policy.decision(for: .kokoro, characterCount: 20_000), .freeTextTooLong(characterLimit: 5_000))
        // No pass and no fingerprint must not count as a match.
        XCTAssertEqual(AccessPolicy(ownsPro: false).decision(for: .kokoro, characterCount: 20_000),
                       .freeTextTooLong(characterLimit: 5_000))
        // It never opens a Pro model.
        XCTAssertEqual(policy.decision(for: .caramel2, characterCount: 10, fingerprint: "chapter 1"), .locked)
    }

    func testProRemovesTheKokoroLimit() {
        let policy = AccessPolicy(ownsPro: true)
        XCTAssertEqual(policy.decision(for: .kokoro, characterCount: 1_000_000), .allowed)
        XCTAssertNil(policy.characterLimit(for: .kokoro))
        XCTAssertNil(policy.characterLimit(for: .zonos3Mini))
    }

    func testCharacterLimitFollowsAdCredits() {
        var policy = AccessPolicy(ownsPro: false)
        XCTAssertNil(policy.characterLimit(for: .zonos3Mini))
        policy.addCredit(for: .zonos3Mini)
        XCTAssertEqual(policy.characterLimit(for: .zonos3Mini), 500)
    }

    func testProModelsLockedWithoutProOrCredit() {
        let policy = AccessPolicy(ownsPro: false)
        XCTAssertEqual(policy.decision(for: .zonos3Mini, characterCount: 10), .locked)
        XCTAssertEqual(policy.decision(for: .voxcpm2, characterCount: 10), .locked)
        XCTAssertFalse(policy.canUse(.voxcpm2))
    }

    func testOwningProUnlocksEverythingWithUnlimitedLength() {
        let policy = AccessPolicy(ownsPro: true)
        XCTAssertEqual(policy.decision(for: .zonos3Mini, characterCount: 5_000_000), .allowed)
        XCTAssertEqual(policy.decision(for: .voxcpm2, characterCount: 5_000_000), .allowed)
    }

    func testAdCreditGivesOneTrialUpTo500Characters() {
        var policy = AccessPolicy(ownsPro: false)
        policy.addCredit(for: .zonos3Mini)
        XCTAssertEqual(policy.decision(for: .zonos3Mini, characterCount: 500), .trial(characterLimit: 500))
        XCTAssertEqual(policy.decision(for: .zonos3Mini, characterCount: 501), .trialTextTooLong(characterLimit: 500))
        // Credits are per model.
        XCTAssertEqual(policy.decision(for: .voxcpm2, characterCount: 10), .locked)
        XCTAssertTrue(policy.consumeCredit(for: .zonos3Mini))
        XCTAssertFalse(policy.consumeCredit(for: .zonos3Mini))
        XCTAssertEqual(policy.decision(for: .zonos3Mini, characterCount: 10), .locked)
    }

    func testExportSampleRates() {
        XCTAssertEqual(ExportSampleRate.default.rawValue, ModelID.kokoro.sampleRate)
        XCTAssertEqual(ExportSampleRate(rawValue: 44_100)?.label, "44.1 kHz")
        XCTAssertNil(ExportSampleRate(rawValue: 0), "nothing saved yet")
    }

    func testExportFormats() {
        XCTAssertEqual(ExportFormat.default, .mp3)
        XCTAssertEqual(ExportFormat.mp3.fileExtension, "mp3")
        XCTAssertEqual(ExportFormat.mp3BitRate(sampleRate: 24_000), 160_000)
        XCTAssertEqual(ExportFormat.mp3BitRate(sampleRate: 48_000), 192_000)
        XCTAssertEqual(ExportFormat.aac192.fileExtension, "m4a")
        XCTAssertEqual(ExportFormat.wav.fileExtension, "wav")
        XCTAssertEqual(ExportFormat.aacBitRate(sampleRate: 24_000), 144_000)
        XCTAssertEqual(ExportFormat.aacBitRate(sampleRate: 44_100), 192_000)
        XCTAssertEqual(ExportFormat.aac192.estimatedBytesPerSecond(sampleRate: 48_000), 24_000)
        XCTAssertEqual(ExportFormat.aac192.estimatedBytesPerSecond(sampleRate: 24_000), 18_000)
        XCTAssertEqual(ExportFormat.wav.estimatedBytesPerSecond(sampleRate: 48_000), 96_000)
    }
}

final class LibraryTests: XCTestCase {
    func testTitles() {
        XCTAssertEqual(GenerationRecord.makeTitle(from: "  Hello\n\nworld  "), "Hello world")
        XCTAssertEqual(GenerationRecord.makeTitle(from: ""), "Untitled")
        let long = String(repeating: "word ", count: 40)
        let title = GenerationRecord.makeTitle(from: long)
        XCTAssertTrue(title.hasSuffix("…"))
        XCTAssertLessThanOrEqual(title.count, 61)
        XCTAssertFalse(title.dropLast().hasSuffix(" "))
    }

    func testDurations() {
        XCTAssertEqual(GenerationRecord.formatDuration(0), "0:00")
        XCTAssertEqual(GenerationRecord.formatDuration(42.4), "0:42")
        XCTAssertEqual(GenerationRecord.formatDuration(725), "12:05")
        XCTAssertEqual(GenerationRecord.formatDuration(3800), "1:03:20")
    }

    func testIndexRoundTripAndOrdering() throws {
        let old = GenerationRecord(createdAt: Date(timeIntervalSince1970: 1_000), model: .kokoro, voice: "af_heart",
                                   precision: .fp16, fileName: "a.caf", characterCount: 10, durationSeconds: 1,
                                   title: "Old", isComplete: true)
        var new = old
        new.id = UUID(); new.createdAt = Date(timeIntervalSince1970: 2_000); new.title = "New"
        var index = LibraryIndex()
        index.upsert(old)
        index.upsert(new)
        XCTAssertEqual(index.sorted.map(\.title), ["New", "Old"])
        var edited = old; edited.title = "Old (edited)"
        index.upsert(edited)
        XCTAssertEqual(index.records.count, 2)

        let decoded = try LibraryIndex.decode(index.encoded())
        XCTAssertEqual(decoded, index)
        XCTAssertEqual(decoded.sorted.last?.title, "Old (edited)")

        XCTAssertNotNil(index.remove(id: old.id))
        XCTAssertNil(index.remove(id: old.id))
        XCTAssertEqual(index.records.count, 1)
    }

    func testFindsTheReadingAlreadyMadeFromTheSameText() throws {
        func record(_ title: String, at time: Double, recipe: String?, complete: Bool = true) -> GenerationRecord {
            GenerationRecord(createdAt: Date(timeIntervalSince1970: time), model: .kokoro, voice: "am_adam", precision: .fp16,
                             fileName: "\(title).caf", characterCount: 10, durationSeconds: 1, title: title,
                             isComplete: complete, recipe: recipe)
        }
        let index = LibraryIndex(records: [
            record("newer", at: 2_000, recipe: "a"),
            record("older", at: 1_000, recipe: "a"),
            record("stopped", at: 3_000, recipe: "a", complete: false),
            record("stopped only", at: 3_000, recipe: "b", complete: false),
            record("before recipes", at: 4_000, recipe: nil),
        ])
        let saved = try LibraryIndex.decode(index.encoded())
        XCTAssertEqual(saved.finished(recipe: "a")?.title, "newer")
        XCTAssertNil(saved.finished(recipe: "b"))
        XCTAssertNil(saved.finished(recipe: "c"))
    }
}

final class RemoteFileTests: XCTestCase {
    func testGlob() {
        XCTAssertTrue(Glob.matches("kokoro_5s.mlmodelc/weights/weight.bin", "kokoro_5s.mlmodelc/*"))
        XCTAssertTrue(Glob.matches("voices/af_heart.json", "voices/*.json"))
        XCTAssertFalse(Glob.matches("voices/readme.txt", "voices/*.json"))
        XCTAssertTrue(Glob.matches("config.json", "config.json"))
        XCTAssertFalse(Glob.matches("config.json.bak", "config.json"))
        XCTAssertTrue(Glob.matches("a.b", "a?b"))
    }

    func testParsesHuggingFaceListing() throws {
        let json = """
        {"sha":"abc","siblings":[
          {"rfilename":"README.md","size":1200},
          {"rfilename":".gitattributes","size":10},
          {"rfilename":"kokoro_5s.mlmodelc/weights/weight.bin","size":324600000,
           "lfs":{"sha256":"deadbeef","size":324600000}},
          {"rfilename":"voices/af heart.json","size":500},
          {"rfilename":"notes/other.bin","size":5}
        ]}
        """
        let source = RemoteSource(repo: "org/model", revision: "rev1",
                                  patterns: ["kokoro_5s.mlmodelc/*", "voices/*.json", "README.md"])
        let files = try source.files(fromListing: Data(json.utf8))
        XCTAssertEqual(files.map(\.path), ["README.md", "kokoro_5s.mlmodelc/weights/weight.bin", "voices/af heart.json"])
        XCTAssertEqual(files[1].sha256, "deadbeef")
        XCTAssertNil(files[0].sha256)
        XCTAssertEqual(files.reduce(0) { $0 + $1.size }, 324_601_700)
        XCTAssertEqual(files[2].url.absoluteString, "https://huggingface.co/org/model/resolve/rev1/voices/af%20heart.json")
    }

    func testVariantSources() {
        // Kokoro FP16 is inside the app; its other versions are Apple-hosted asset packs.
        XCTAssertNil(RemoteSource.forVariant(ModelCatalog.variant(.kokoro, .int8)!))
        XCTAssertEqual(ModelCatalog.variant(.kokoro, .fp32)!.assetPack, "KokoroFP32")
        XCTAssertFalse(ModelCatalog.variant(.kokoro, .fp32)!.comesWithApp)
        XCTAssertTrue(ModelCatalog.variant(.kokoro, .fp16)!.comesWithApp)
        XCTAssertNil(ModelCatalog.variant(.kokoro, .fp16)!.assetPack)
        XCTAssertNotNil(RemoteSource.forVariant(ModelCatalog.variant(.voxcpm2, .int8)!))
        XCTAssertNil(RemoteSource.forVariant(ModelCatalog.variant(.zonos3Mini, .fp32)!))
    }

    func testProgressLabel() {
        let p = DownloadProgress(totalBytes: 1_300_000_000, completedBytes: 120_000_000)
        XCTAssertEqual(p.label, "120 MB of 1.3 GB")
        XCTAssertEqual(p.fraction, 120.0 / 1300.0, accuracy: 1e-9)
        XCTAssertEqual(DownloadProgress(totalBytes: 0).fraction, 0)
    }
}
