import XCTest
@testable import TTSCore

final class CatalogAndDeviceTests: XCTestCase {
    let gb: Int64 = 1_073_741_824 // how iOS reports physical memory (GiB)

    func testDefaultPrecisionIsFP16() {
        XCTAssertEqual(Precision.default, .fp16)
    }

    func testVoxCPM2HasNoFP32() {
        XCTAssertEqual(ModelCatalog.supportedPrecisions(for: .voxcpm2), [.fp16, .int8])
        XCTAssertNil(ModelCatalog.variant(.voxcpm2, .fp32))
    }

    func testEveryModelHasFP16AndFP8() {
        XCTAssertEqual(ModelCatalog.supportedPrecisions(for: .caramel2), [.fp16]) // published in BF16 only
        XCTAssertEqual(ModelCatalog.supportedPrecisions(for: .phonon), [.fp16]) // its Core ML files are FP16
        for model in ModelID.allCases where ![.caramel2, .phonon].contains(model) {
            XCTAssertNotNil(ModelCatalog.variant(model, .fp16), "\(model)")
            XCTAssertNotNil(ModelCatalog.variant(model, .int8), "\(model)")
        }
    }

    func testOnlyKokoroIsFreeAndBundled() {
        XCTAssertEqual(ModelID.kokoro.tier, .free)
        XCTAssertEqual(ModelID.zonos3Mini.tier, .pro)
        XCTAssertEqual(ModelID.voxcpm2.tier, .pro)
        let bundled = ModelCatalog.all.filter(\.isBundled)
        XCTAssertEqual(bundled.map(\.id), ["kokoro-fp16"]) // works at first launch, with no download
        XCTAssertEqual(ModelCatalog.all.filter(\.comesWithApp).map(\.id), ["kokoro-fp16"])
        XCTAssertEqual(ModelCatalog.defaultPrecision(for: .kokoro), .fp16)
    }

    func testNativeSampleRates() {
        XCTAssertEqual(ModelID.kokoro.sampleRate, 48_000)
        XCTAssertEqual(ModelID.zonos3Mini.sampleRate, 44_100)
        XCTAssertEqual(ModelID.voxcpm2.sampleRate, 48_000)
        XCTAssertEqual(ModelID.kokoro.sampleRateLabel, "48 kHz")
        XCTAssertEqual(ModelID.zonos3Mini.sampleRateLabel, "44.1 kHz")
        XCTAssertEqual(ModelID.voxcpm2.sampleRateLabel, "48 kHz")
    }

    func testSizes() {
        XCTAssertEqual(SizeFormatter.string(fromBytes: 0), "0 bytes")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 512_000), "512 KB")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 4_500_000), "4.5 MB")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 94_000_000), "94 MB")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 335_000_000), "335 MB")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 1_600_000_000), "1.6 GB")
        XCTAssertEqual(SizeFormatter.string(fromBytes: 2_000_000_000), "2 GB")
    }

    func testIPhone11RunsBundledKokoro() {
        let iPhone11 = DeviceCapability(physicalMemoryBytes: 4 * gb, availableMemoryBytes: 2 * gb, freeDiskBytes: 10 * gb)
        let kokoro = ModelCatalog.variant(.kokoro, .fp16)!
        XCTAssertEqual(iPhone11.verdict(for: kokoro, alreadyInstalled: true), .ok)
        // FP16 is inside the app, so it runs with nothing downloaded.
        XCTAssertEqual(iPhone11.effectivePrecision(for: .kokoro, preferred: .fp16, installed: []), .fp16)
        XCTAssertEqual(iPhone11.effectivePrecision(for: .kokoro, preferred: .fp32, installed: ["kokoro-fp32"]), .fp32)
        // A downloaded FP32 doesn't take over from FP16 unless it's chosen.
        XCTAssertEqual(iPhone11.effectivePrecision(for: .kokoro, preferred: .fp16, installed: ["kokoro-fp32"]), .fp16)
        // FP32 chosen, then deleted.
        XCTAssertEqual(iPhone11.effectivePrecision(for: .kokoro, preferred: .fp32, installed: []), .fp16)
    }

    func testVoxCPM2BlockedOnIPhone11ButOKOnBigIPad() {
        let iPhone11 = DeviceCapability(physicalMemoryBytes: 4 * gb, availableMemoryBytes: 2 * gb, freeDiskBytes: 50 * gb)
        let iPadM5 = DeviceCapability(physicalMemoryBytes: 16 * gb, availableMemoryBytes: 10 * gb, freeDiskBytes: 50 * gb)
        let fake = ModelVariant(model: .voxcpm2, precision: .fp16, downloadBytes: 4_600_000_000,
                                ramBytes: 5_500_000_000, source: .huggingFace(repo: "example/voxcpm2"))
        XCTAssertEqual(iPhone11.verdict(for: fake, alreadyInstalled: false), .needsMoreMemory(neededBytes: 5_500_000_000))
        XCTAssertEqual(iPadM5.verdict(for: fake, alreadyInstalled: false), .ok)
    }

    func testVoxCPM2MemoryGates() {
        let iPhone6GB = DeviceCapability(physicalMemoryBytes: 6 * gb, availableMemoryBytes: 3 * gb, freeDiskBytes: 50 * gb)
        let iPhone8GB = DeviceCapability(physicalMemoryBytes: 8 * gb, availableMemoryBytes: 4 * gb, freeDiskBytes: 50 * gb)
        let iPad12GB = DeviceCapability(physicalMemoryBytes: 12 * gb, availableMemoryBytes: 7 * gb, freeDiskBytes: 50 * gb)
        let int8 = ModelCatalog.variant(.voxcpm2, .int8)!
        let fp16 = ModelCatalog.variant(.voxcpm2, .fp16)!
        XCTAssertFalse(iPhone6GB.verdict(for: int8, alreadyInstalled: false).isOK)
        XCTAssertTrue(iPhone8GB.verdict(for: int8, alreadyInstalled: false).isOK)
        XCTAssertFalse(iPhone8GB.verdict(for: fp16, alreadyInstalled: false).isOK)
        XCTAssertTrue(iPad12GB.verdict(for: fp16, alreadyInstalled: false).isOK)
    }

    func testVoxCPM2DownloadsAreSingleFileAndPinned() throws {
        let source = try XCTUnwrap(RemoteSource.forVariant(ModelCatalog.variant(.voxcpm2, .fp16)!))
        XCTAssertEqual(source.revision.count, 40)
        let listing = """
        {"siblings": [{"rfilename": "config.json", "size": 5289}, {"rfilename": "model.safetensors", "size": 10},
         {"rfilename": "model-00001.safetensors", "size": 10}, {"rfilename": "model-00002.safetensors", "size": 10},
         {"rfilename": "model.safetensors.index.json", "size": 10}, {"rfilename": "tokenizer.json", "size": 10},
         {"rfilename": "tokenizer_config.json", "size": 10}, {"rfilename": "README.md", "size": 10}]}
        """
        let names = try source.files(fromListing: Data(listing.utf8)).map(\.path)
        XCTAssertEqual(names, ["config.json", "model.safetensors", "tokenizer.json", "tokenizer_config.json"])
    }

    func testMemoryFitBadges() {
        let iPhone8GB = DeviceCapability(physicalMemoryBytes: 8 * gb, availableMemoryBytes: 4 * gb, freeDiskBytes: 50 * gb)
        let mac24GB = DeviceCapability(physicalMemoryBytes: 24 * gb, availableMemoryBytes: 16 * gb, freeDiskBytes: 50 * gb)
        XCTAssertEqual(iPhone8GB.memoryFit(for: ModelCatalog.variant(.kokoro, .fp32)!), .comfortable)
        XCTAssertEqual(iPhone8GB.memoryFit(for: ModelCatalog.variant(.voxcpm2, .int8)!), .tight)
        XCTAssertEqual(iPhone8GB.memoryFit(for: ModelCatalog.variant(.voxcpm2, .fp16)!), .tooLarge)
        XCTAssertEqual(mac24GB.memoryFit(for: ModelCatalog.variant(.voxcpm2, .fp16)!), .comfortable)
        // Red can't be used; yellow can.
        XCTAssertFalse(iPhone8GB.verdict(for: ModelCatalog.variant(.voxcpm2, .fp16)!, alreadyInstalled: true).isOK)
        XCTAssertTrue(iPhone8GB.verdict(for: ModelCatalog.variant(.voxcpm2, .int8)!, alreadyInstalled: true).isOK)
    }

    func testCaramel2IsTheFirstProModelAndFitsAn8GBDevice() throws {
        XCTAssertEqual(ModelID.allCases.first { $0.tier == .pro }, .caramel2)
        XCTAssertEqual(ModelID.proDefault, .caramel2)
        let caramel = ModelCatalog.variant(.caramel2, .fp16)!
        func device(_ size: Int64) -> DeviceCapability {
            DeviceCapability(physicalMemoryBytes: size * gb, availableMemoryBytes: 0, freeDiskBytes: 50 * gb)
        }
        XCTAssertEqual(device(6).memoryFit(for: caramel), .tooLarge)
        XCTAssertEqual(device(8).memoryFit(for: caramel), .tight)
        XCTAssertEqual(device(12).memoryFit(for: caramel), .comfortable)
        let source = try XCTUnwrap(RemoteSource.forVariant(caramel))
        XCTAssertEqual(source.revision.count, 40)
        let listing = #"{"siblings": [{"rfilename": "caramel.py"}, {"rfilename": "config.json"}, {"rfilename": "NOTICE"}, {"rfilename": "model.safetensors"}, {"rfilename": "cover.png"}]}"#
        XCTAssertEqual(try source.files(fromListing: Data(listing.utf8)).map(\.path), ["NOTICE", "config.json", "model.safetensors"])
    }

    func testPhononRunsOnTheSmallestDevice() throws {
        let phonon = ModelCatalog.variant(.phonon, .fp16)!
        XCTAssertEqual(ModelID.phonon.tier, .pro)
        let iPhone11 = DeviceCapability(physicalMemoryBytes: 4 * gb, availableMemoryBytes: 2 * gb, freeDiskBytes: 10 * gb)
        XCTAssertEqual(iPhone11.memoryFit(for: phonon), .comfortable)
        XCTAssertEqual(iPhone11.verdict(for: phonon, alreadyInstalled: false), .ok)
        let source = try XCTUnwrap(RemoteSource.forVariant(phonon))
        XCTAssertEqual(source.revision.count, 40)
        let listing = #"{"siblings": [{"rfilename": "README.md"}, {"rfilename": "bundle.json"}, {"rfilename": "flow-c1200.mlpackage/Data/com.apple.CoreML/weights/weight.bin"}, {"rfilename": "voices/Fairy Godmother.safetensors"}]}"#
        let files = try source.files(fromListing: Data(listing.utf8))
        XCTAssertEqual(files.map(\.path), ["bundle.json", "flow-c1200.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
                                           "voices/Fairy Godmother.safetensors"])
        XCTAssertTrue(files[2].url.absoluteString.hasSuffix("/voices/Fairy%20Godmother.safetensors"))
    }

    func testStorageCheckIncludesSafetyMargin() {
        let device = DeviceCapability(physicalMemoryBytes: 8 * gb, availableMemoryBytes: 4 * gb, freeDiskBytes: 400_000_000)
        let int8 = ModelCatalog.variant(.kokoro, .int8)!
        XCTAssertEqual(device.verdict(for: int8, alreadyInstalled: false), .needsMoreStorage(neededBytes: int8.downloadBytes))
        XCTAssertEqual(device.verdict(for: int8, alreadyInstalled: true), .ok)
    }

    func testNotYetConvertedVariantsAreGreyedOut() {
        let device = DeviceCapability(physicalMemoryBytes: 16 * gb, availableMemoryBytes: 10 * gb, freeDiskBytes: 100 * gb)
        let v = ModelCatalog.variant(.zonos3Mini, .fp32)!
        XCTAssertEqual(device.verdict(for: v, alreadyInstalled: false), .notYetAvailable)
        XCTAssertEqual(DeviceCapability.Verdict.notYetAvailable.reason, "Coming soon")
    }

    func testFallsBackToBundledWhenPreferredNotInstalled() {
        let device = DeviceCapability(physicalMemoryBytes: 4 * gb, availableMemoryBytes: 2 * gb, freeDiskBytes: 10 * gb)
        // User picked 8-bit but has not downloaded it yet → use the bundled FP16.
        XCTAssertEqual(device.effectivePrecision(for: .kokoro, preferred: .int8, installed: []), .fp16)
        XCTAssertEqual(device.effectivePrecision(for: .kokoro, preferred: .int8, installed: ["kokoro-fp32"]), .fp16)
        XCTAssertEqual(device.effectivePrecision(for: .kokoro, preferred: .int8, installed: ["kokoro-int8"]), .int8)
        // Pro models aren't installed at all → nothing to run.
        XCTAssertNil(device.effectivePrecision(for: .zonos3Mini, preferred: .fp16, installed: []))
    }

    func testMemoryCheckBeforeLoadingOnlyStopsSureFailures() {
        let vox = ModelCatalog.variant(.voxcpm2, .int8)!
        func free(_ bytes: Int64) -> Bool {
            DeviceCapability(physicalMemoryBytes: 8_000_000_000, availableMemoryBytes: bytes, freeDiskBytes: 0).hasMemoryToLoadNow(vox)
        }
        XCTAssertFalse(free(1_000_000_000))
        XCTAssertTrue(free(3_500_000_000))
        XCTAssertTrue(free(0), "unknown")
    }
}
