import SwiftUI

/// Every model and library, its license and authors (spec §2). Apache-2.0 requires showing the license.
struct AcknowledgementsView: View {
    private struct Item: Identifiable {
        let name: String, use: String, license: String, url: String
        var id: String { name }
    }

    private var items: [Item] { allItems.filter { EngineRegistry.isIncluded(.zonos3Mini) || !$0.name.lowercased().contains("zonos") } }

    private let allItems: [Item] = [
        Item(name: "Kokoro-82M", use: "Free voice model, by hexgrad", license: "Apache-2.0",
             url: "https://huggingface.co/hexgrad/Kokoro-82M"),
        Item(name: "Kokoro-82M ONNX", use: "Kokoro model files, by the sherpa-onnx team", license: "Apache-2.0",
             url: "https://huggingface.co/csukuangfj/kokoro-multi-lang-v1_0"),
        Item(name: "Kokoro-82M Core ML", use: "Kokoro's word guesser, by aufklarer", license: "Apache-2.0",
             url: "https://huggingface.co/aufklarer/Kokoro-82M-CoreML"),
        Item(name: "LavaSR", use: "Adds the high sounds Kokoro and Phonon lack, by Yatharth Sharma. Runs on our own Swift version of its code",
             license: "Apache-2.0", url: "https://github.com/ysharma3501/LavaSR"),
        Item(name: "CMU Pronouncing Dictionary", use: "Sounds for everyday names and words, by Carnegie Mellon University. Copyright (C) 1993-2015 Carnegie Mellon University",
             license: "BSD-2-Clause", url: "https://github.com/cmusphinx/cmudict"),
        Item(name: "speech-swift", use: "Kokoro's word guesser and the VoxCPM2 engine, by soniqo", license: "Apache-2.0",
             url: "https://github.com/soniqo/speech-swift"),
        Item(name: "swift-transformers", use: "Model file helpers, by Hugging Face", license: "Apache-2.0",
             url: "https://github.com/huggingface/swift-transformers"),
        Item(name: "ZONOS3-Mini", use: "Pro voice model, by Zyphra", license: "Apache-2.0",
             url: "https://huggingface.co/Zyphra/ZONOS3-Mini"),
        Item(name: "mlx-zonos3-tts-swift", use: "ZONOS3-Mini engine for Apple devices, by Xocialize", license: "MIT",
             url: "https://github.com/xocialize/mlx-zonos3-tts-swift"),
        Item(name: "Caramel-2", use: "Pro voice model, by Cloudy (cloudy.so). Copyright 2026 Cloudy Softwares Inc. Distilled from VoxCPM2 by OpenBMB. Runs on our own Swift version of its code",
             license: "Apache-2.0", url: "https://huggingface.co/naklecha/caramel-2"),
        Item(name: "VoxCPM2", use: "Pro voice model, by OpenBMB", license: "Apache-2.0",
             url: "https://huggingface.co/openbmb/VoxCPM2"),
        Item(name: "VoxCPM2 MLX", use: "Apple conversion, by aufklarer", license: "Apache-2.0",
             url: "https://huggingface.co/aufklarer/VoxCPM2-MLX-int8"),
        Item(name: "Phonon 31M", use: "Pro voice model and its voices, by Gradium. Builds on Pocket TTS and Mimi by Kyutai", license: "Apache-2.0",
             url: "https://huggingface.co/gradium/phonon-31m-en"),
        Item(name: "xn-ptts", use: "Runs Phonon, by Gradium", license: "MIT or Apache-2.0",
             url: "https://github.com/gradium-ai/xn-ptts"),
        Item(name: "MLX Swift", use: "Runs Caramel 2 and VoxCPM2, by Apple", license: "MIT",
             url: "https://github.com/ml-explore/mlx-swift"),
        Item(name: "sherpa-onnx", use: "Runs Kokoro and imported Piper voices, by k2-fsa", license: "Apache-2.0",
             url: "https://github.com/k2-fsa/sherpa-onnx"),
        Item(name: "ONNX Runtime", use: "Model runtime used by sherpa-onnx, by Microsoft", license: "MIT",
             url: "https://github.com/microsoft/onnxruntime"),
        Item(name: "LAME", use: "MP3 export, by the LAME project. Linked as a separate library; source at lame.sourceforge.io",
             license: "LGPL-2.0", url: "https://lame.sourceforge.io"),
        Item(name: "LAME.xcframework", use: "LAME packaged for Apple devices, by BB9z", license: "LGPL-2.0",
             url: "https://github.com/BB9z/LAME-xcframework"),
        Item(name: "Google Mobile Ads SDK", use: "Optional ads for free tries, by Google", license: "Google terms",
             url: "https://developers.google.com/admob/ios"),
    ]

    var body: some View {
        ZStack {
            StarfieldView()
            List {
                Section {
                    ForEach(items) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(item.name).font(.headline)
                                Spacer()
                                Text(item.license).font(.caption).foregroundStyle(Theme.accent)
                            }
                            Text(item.use).font(.footnote).foregroundStyle(Theme.secondaryText)
                            if let url = URL(string: item.url) {
                                Link(item.url, destination: url).font(.caption2)
                            }
                        }
                        .padding(.vertical, 2)
                        .skyRow()
                    }
                } footer: {
                    Text("Apache License 2.0: apache.org/licenses/LICENSE-2.0. MIT License: opensource.org/license/mit. LGPL 2.0: gnu.org/licenses/old-licenses/lgpl-2.0.html. Each model's own license file is included with its files.")
                }
            }
            .scrollContentBackground(.hidden)
            .readableWidth()
        }
        .navigationTitle("Acknowledgements")
    }
}
