#!/usr/bin/env python3
"""Make a Swift Playgrounds copy of the app (PocketNarrator.swiftpm) for testing the UI and Kokoro on an iPad.

    python3 scripts/make_playgrounds.py [--speech-swift PATH] [--out DIR]

What the copy leaves out, because Swift Playgrounds can't build it:
  - ZONOS3-Mini (MLX, C++ and Metal code), VoxCPM2, Caramel 2, imported Piper voices (sherpa-onnx binary package)
  - Google ads (binary package). The "Watch an ad" button says ads aren't in this build.
What changes:
  - Kokoro's engine code (soniqo/speech-swift, Apache-2.0) is copied in, because that package also pulls in
    MLX and binary parts. Only the Kokoro files are used, with its Hugging Face downloader removed.
  - Kokoro isn't built in: the copy downloads it from Voices (FP16 335 MB or 8-bit 92 MB). Pass --with-kokoro to
    build in Kokoro FP16 like the real app (needs BundledModels/Kokoro-FP16 from scripts/fetch_kokoro.py).
  - AppConfig.isTestBuild is true: Settings shows "Unlock Pro for testing".
  - Everything is one Swift module, so "import TTSCore" and similar lines are removed.

The main Xcode project is untouched. Run this again after changing the app to refresh the copy.
"""
import argparse
import pathlib
import re
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEECH_SWIFT_URL = "https://github.com/soniqo/speech-swift"
SPEECH_SWIFT_REV = "e2fbb6d3de66ab5cb60440608ce1567e12778e87"  # same as project.yml

# Engines and files Playgrounds can't build. They're compiled out anyway (#if canImport), so this only tidies.
SKIP_APP_FILES = {"Engine/Zonos3Engine.swift", "Engine/VoxCPM2Engine.swift", "Engine/Caramel2Engine.swift",
                  "Engine/PhononEngine.swift",
                  "Engine/PiperEngine.swift"}
# Kokoro files we need. The +Protocols / +Memory extensions only tie it to speech-swift's own protocols.
KOKORO_FILES = [
    "ChinesePhonemizer.swift", "Configuration.swift", "GermanPhonemizer.swift", "HindiPhonemizer.swift",
    "JapanesePhonemizer.swift", "KokoroModel.swift", "KokoroTTS.swift", "LatinPhonemizer.swift",
    "Phonemizer.swift", "PronunciationDicts.swift", "TextChunker.swift",
]
DROP_IMPORTS = re.compile(r"^import (TTSCore|KokoroTTS|AudioCommon)\s*$\n", re.M)

PACKAGE_SWIFT = '''// swift-tools-version: 5.9
// Swift Playgrounds test copy of Pocket Narrator, made by scripts/make_playgrounds.py. Don't edit by hand;
// change the main project and run the script again.
import PackageDescription
import AppleProductTypes

let package = Package(
    name: "Pocket Narrator",
    platforms: [
        .iOS("18.0")
    ],
    products: [
        .iOSApplication(
            name: "Pocket Narrator",
            targets: ["AppModule"],
            bundleIdentifier: "com.example.pocketnarrator.test",
            teamIdentifier: "",
            displayVersion: "1.0.0",
            bundleVersion: "1",
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.indigo),
            supportedDeviceFamilies: [
                .pad,
                .phone
            ],
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeRight,
                .landscapeLeft,
                .portraitUpsideDown(.when(deviceFamilies: [.pad]))
            ],
            capabilities: [
                .microphone(purposeString: "To make a voice from your recording. The recording stays on this device."),
                .speechRecognition(purposeString: "To write down the words in your voice recording, on this device, so the copied voice sounds closer to you.")
            ],
            appCategory: .productivity
        )
    ],
    targets: [
        .executableTarget(
            name: "AppModule",
            path: ".",
            exclude: ["THIRD_PARTY_NOTICES.md", "README.md"],
            resources: [
                .copy("Resources/Samples")KOKORO_RESOURCE
            ]
        )
    ]
)
'''

README = '''# Pocket Narrator (Swift Playgrounds test copy)

Open this folder in Swift Playgrounds on an iPad and press Run.

- Kokoro is the only voice model here. Download it once from Voices.
- ZONOS3-Mini, imported models and ads aren't in this copy. They show as not available.
- Settings > Testing > "Unlock Pro for testing" opens the Pro screens without buying anything.

Made by scripts/make_playgrounds.py from the main project. Changes made here are lost when it is made again.
'''

NOTICES = '''# Third-party code in this copy

Sources/Kokoro contains files from soniqo/speech-swift (https://github.com/soniqo/speech-swift),
commit {rev}, under the Apache License 2.0 (full text below). Changes: removed the Hugging Face
downloader and the links to the package's other modules; non-English word lists are not loaded.

---

{license}
'''

KOKORO_SHIMS = '''// Replaces the two small pieces of speech-swift's AudioCommon module that the Kokoro files use.
// Copied from soniqo/speech-swift (Apache-2.0); see THIRD_PARTY_NOTICES.md.
import CoreML
import Foundation
import os

/// speech-swift lets an environment variable override Core ML's hardware choice in its CI. Not needed here.
public enum CoreMLComputeUnitsResolver {
    public static func resolved(default fallback: MLComputeUnits) -> MLComputeUnits { fallback }
}

public enum AudioLog {
    public static let modelLoading = Logger(subsystem: "com.pocketnarrator.kokoro", category: "ModelLoading")
    public static let inference = Logger(subsystem: "com.pocketnarrator.kokoro", category: "Inference")
}

public enum AudioModelError: Error, LocalizedError {
    case modelLoadFailed(modelId: String, reason: String, underlying: Error? = nil)
    case weightLoadingFailed(path: String, underlying: Error? = nil)
    case inferenceFailed(operation: String, reason: String)
    case invalidConfiguration(model: String, reason: String)
    case voiceNotFound(voice: String, searchPath: String)

    public var errorDescription: String? {
        switch self {
        case .modelLoadFailed(let modelId, let reason, let underlying):
            var msg = "Failed to load model '\\(modelId)': \\(reason)"
            if let underlying { msg += " (\\(underlying.localizedDescription))" }
            return msg
        case .weightLoadingFailed(let path, let underlying):
            var msg = "Failed to load weights from '\\(path)'"
            if let underlying { msg += ": \\(underlying.localizedDescription)" }
            return msg
        case .inferenceFailed(let operation, let reason):
            return "Inference failed during \\(operation): \\(reason)"
        case .invalidConfiguration(let model, let reason):
            return "Invalid configuration for '\\(model)': \\(reason)"
        case .voiceNotFound(let voice, let searchPath):
            return "Voice preset '\\(voice)' not found at '\\(searchPath)'"
        }
    }
}
'''


def sub_once(text: str, old: str, new: str, where: str) -> str:
    if text.count(old) != 1:
        sys.exit(f"make_playgrounds: expected one match in {where} for:\n{old}")
    return text.replace(old, new)


def patch_kokoro(name: str, text: str) -> str:
    text = DROP_IMPORTS.sub("", text)
    if name == "KokoroTTS.swift":
        # The app always hands Kokoro a folder that already holds the files (ModelStore downloads them).
        start = text.index("        let cacheDir = try cacheDir ?? HuggingFaceDownloader")
        end = text.index("        // Load vocabulary")
        text = text[:start] + (
            "        guard let cacheDir else {\n"
            "            throw AudioModelError.modelLoadFailed(modelId: modelId, reason: \"no model folder given\")\n"
            "        }\n"
            "        _ = offlineMode\n\n"
        ) + text[end:]
        text = sub_once(text, "        downloadOptions: DownloadOptions = .init(),\n", "", name)
    if name == "PronunciationDicts.swift":
        # French, Portuguese and Hindi word lists aren't needed in an English-only app.
        start = text.index("    private static func loadJSON(")
        end = text.index("    // MARK: - French")
        text = text[:start] + (
            "    private static func loadJSON(_ name: String) -> [String: String] { [:] }\n\n"
        ) + text[end:]
    return text


def patch_app(rel: str, text: str) -> str:
    text = DROP_IMPORTS.sub("", text)
    if rel == "Support/AppConfig.swift":
        text = sub_once(text, "static let isTestBuild = false", "static let isTestBuild = true", rel)
    return text



RETIRED = """make_playgrounds: retired. Kokoro now runs on sherpa-onnx (a binary package Swift Playgrounds can't use),
so this copy can't read anything. Test on a real device through TestFlight instead (docs/HANDOFF.md)."""

def main() -> None:
    sys.exit(RETIRED)
    ap = argparse.ArgumentParser()
    ap.add_argument("--speech-swift", type=pathlib.Path, help="local checkout of soniqo/speech-swift")
    ap.add_argument("--out", type=pathlib.Path, default=ROOT / "build")
    ap.add_argument("--with-kokoro", action="store_true", help="build in Kokoro FP16 (about 320 MB more)")
    args = ap.parse_args()

    speech = args.speech_swift
    if speech is None:
        speech = ROOT / "build" / "speech-swift"
        if not speech.exists():
            subprocess.run(["git", "clone", "--filter=blob:none", "--no-checkout", SPEECH_SWIFT_URL, str(speech)], check=True)
            subprocess.run(["git", "-C", str(speech), "checkout", SPEECH_SWIFT_REV], check=True)
    head = subprocess.run(["git", "-C", str(speech), "rev-parse", "HEAD"], capture_output=True, text=True).stdout.strip()
    if head != SPEECH_SWIFT_REV:
        sys.exit(f"make_playgrounds: speech-swift is at {head}, expected {SPEECH_SWIFT_REV}")

    out = args.out / "PocketNarrator.swiftpm"
    if out.exists():
        shutil.rmtree(out)
    (out / "Sources").mkdir(parents=True)

    # App code
    app = ROOT / "App"
    for f in sorted(app.rglob("*.swift")):
        rel = f.relative_to(app).as_posix()
        if rel in SKIP_APP_FILES:
            continue
        dest = out / "Sources" / "App" / rel
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(patch_app(rel, f.read_text()))
    shutil.copytree(app / "Assets.xcassets", out / "Assets.xcassets")

    # Shared logic (the TTSCore package)
    core = ROOT / "Packages" / "TTSCore" / "Sources" / "TTSCore"
    for f in sorted(core.glob("*.swift")):
        dest = out / "Sources" / "Core" / f.name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_text(DROP_IMPORTS.sub("", f.read_text()))

    # Kokoro engine
    kokoro = speech / "Sources" / "KokoroTTS"
    kdir = out / "Sources" / "Kokoro"
    kdir.mkdir(parents=True)
    for name in KOKORO_FILES:
        # Swift refuses two files with the same name in one module (Core has a TextChunker.swift too).
        (kdir / f"Kokoro{name}" if not name.startswith("Kokoro") else kdir / name).write_text(
            patch_kokoro(name, (kokoro / name).read_text()))
    (kdir / "KokoroShims.swift").write_text(KOKORO_SHIMS)

    # Voice samples for every voice (the Pro ones play as samples even though their models aren't in this copy)
    samples = out / "Resources" / "Samples"
    samples.mkdir(parents=True)
    for clip in sorted((ROOT / "Resources" / "Samples").glob("*.m4a")):
        shutil.copy2(clip, samples / clip.name)

    kokoro_dir = ROOT / "BundledModels" / "Kokoro-FP16"
    with_kokoro = args.with_kokoro and (kokoro_dir / "vocab_index.json").exists()
    if with_kokoro:
        shutil.copytree(kokoro_dir, out / "Resources" / "BundledModels" / "Kokoro-FP16")
    (out / "Package.swift").write_text(PACKAGE_SWIFT.replace(
        "KOKORO_RESOURCE", ',\n                .copy("Resources/BundledModels")' if with_kokoro else ""))
    (out / "README.md").write_text(README)
    (out / "THIRD_PARTY_NOTICES.md").write_text(
        NOTICES.format(rev=SPEECH_SWIFT_REV, license=(speech / "LICENSE").read_text()))

    leftover = [p for p in out.rglob("*.swift")
                if re.search(r"^import (TTSCore|KokoroTTS|AudioCommon)\b", p.read_text(), re.M)]
    if leftover:
        sys.exit(f"make_playgrounds: imports left in {leftover}")
    print(out)


if __name__ == "__main__":
    main()
