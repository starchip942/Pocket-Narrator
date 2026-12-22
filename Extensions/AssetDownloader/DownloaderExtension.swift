import BackgroundAssets
import ExtensionFoundation
import StoreKit

/// Lets the system download the Apple-hosted asset packs for Kokoro's FP32 and 8-bit versions, when chosen, even while
/// the app isn't running. KokoroFP16 is an old pack that installed with the app; that model is inside the app now.
@main
struct DownloaderExtension: StoreDownloaderExtension {
    func shouldDownload(_ assetPack: AssetPack) -> Bool {
        assetPack.id != "KokoroFP16"
    }
}
