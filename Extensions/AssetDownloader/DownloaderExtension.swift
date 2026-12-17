import BackgroundAssets
import ExtensionFoundation
import StoreKit

/// Lets the system download Kokoro's Apple-hosted asset packs (FP32 with the app, FP16 / 8-bit when chosen) even
/// while the app isn't running. Every pack is wanted; the app decides which one to ask for.
@main
struct DownloaderExtension: StoreDownloaderExtension {
    func shouldDownload(_ assetPack: AssetPack) -> Bool {
        true
    }
}
