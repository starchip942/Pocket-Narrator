import Foundation
import TTSCore

// upscale <lavasr.safetensors> <file.wav>...   24 kHz mono 16-bit WAV in, 48 kHz at the app's loudness in its place.
let arguments = Array(CommandLine.arguments.dropFirst())
guard arguments.count > 1 else { print("usage: upscale <lavasr.safetensors> <file.wav>..."); exit(1) }
let upscaler = try VoiceUpscaler(file: URL(fileURLWithPath: arguments[0]))

func little(_ value: Int, _ bytes: Int) -> Data { Data((0..<bytes).map { UInt8(value >> (8 * $0) & 255) }) }

for path in arguments.dropFirst() {
    let url = URL(fileURLWithPath: path), data = [UInt8](try Data(contentsOf: url))
    func number(_ at: Int, _ bytes: Int) -> Int { (0..<bytes).reduce(0) { $0 | Int(data[at + $1]) << (8 * $1) } }
    var at = 12, format = 0, sound = 0..<0
    while at + 8 <= data.count {
        let name = String(decoding: data[at..<(at + 4)], as: UTF8.self), size = number(at + 4, 4)
        if name == "fmt " { format = at + 8 }
        if name == "data" { sound = (at + 8)..<min(data.count, at + 8 + size) }
        at += 8 + size + size % 2
    }
    guard format > 0, number(format, 2) == 1, number(format + 2, 2) == 1, number(format + 4, 4) == VoiceUpscaler.inputRate,
          number(format + 14, 2) == 16 else { print("\(path): not a 24 kHz mono 16-bit WAV"); exit(1) }
    let samples = stride(from: sound.lowerBound, to: sound.upperBound - 1, by: 2).map {
        Float(Int16(truncatingIfNeeded: number($0, 2))) / 32_768
    }
    let out = VoiceMastering.master(upscaler.process(samples)), peak = max(1, out.map(abs).max() ?? 1), rate = VoiceUpscaler.outputRate
    var wav = Data("RIFF".utf8) + little(36 + out.count * 2, 4) + Data("WAVEfmt ".utf8) + little(16, 4) + little(1, 2) + little(1, 2)
    wav += little(rate, 4) + little(rate * 2, 4) + little(2, 2) + little(16, 2) + Data("data".utf8) + little(out.count * 2, 4)
    for sample in out { wav += little(Int(UInt16(bitPattern: Int16(sample / peak * 32_767))), 2) }
    try wav.write(to: url)
    print(url.lastPathComponent)
}
