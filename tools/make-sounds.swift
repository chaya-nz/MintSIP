// Generates MintSIP's sounds as 16-bit mono WAV files, so the app ships no third-party audio.
// Usage: swift tools/make-sounds.swift Resources
import Foundation

let rate = 16_000.0
let outDir = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources"

/// One tone segment: frequencies (Hz) mixed together, or silence when empty.
struct Seg { var freqs: [Double]; var seconds: Double; var volume = 0.35 }

func render(_ segs: [Seg]) -> [Int16] {
    var out: [Int16] = []
    for s in segs {
        let n = Int(s.seconds * rate)
        let fade = min(Int(0.008 * rate), n / 2)   // short fades stop clicks between segments
        for i in 0..<n {
            guard !s.freqs.isEmpty else { out.append(0); continue }
            let t = Double(i) / rate
            var v = s.freqs.reduce(0.0) { $0 + sin(2 * .pi * $1 * t) } / Double(s.freqs.count)
            let edge = min(i, n - 1 - i)
            if edge < fade { v *= Double(edge) / Double(fade) }
            out.append(Int16(max(-1, min(1, v * s.volume)) * Double(Int16.max)))
        }
    }
    return out
}

func wav(_ samples: [Int16]) -> Data {
    var d = Data()
    func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { d.append(contentsOf: $0) } }
    let bytes = UInt32(samples.count * 2)
    d.append(contentsOf: Array("RIFF".utf8)); u32(36 + bytes); d.append(contentsOf: Array("WAVE".utf8))
    d.append(contentsOf: Array("fmt ".utf8)); u32(16); u16(1); u16(1); u32(UInt32(rate)); u32(UInt32(rate) * 2); u16(2); u16(16)
    d.append(contentsOf: Array("data".utf8)); u32(bytes)
    for s in samples { u16(UInt16(bitPattern: s)) }
    return d
}

let sounds: [String: [Seg]] = [
    // Incoming call, looped: a soft two-note chime, twice, then a pause.
    "ringtone": [Seg(freqs: [659.3, 1318.5], seconds: 0.18), Seg(freqs: [880, 1760], seconds: 0.30), Seg(freqs: [], seconds: 0.25),
                 Seg(freqs: [659.3, 1318.5], seconds: 0.18), Seg(freqs: [880, 1760], seconds: 0.30), Seg(freqs: [], seconds: 1.8)],
    // Call waiting: two short quiet beeps.
    "ringing2": [Seg(freqs: [880], seconds: 0.12, volume: 0.25), Seg(freqs: [], seconds: 0.10), Seg(freqs: [880], seconds: 0.12, volume: 0.25)],
    // Call ended: a short falling pair.
    "hangup": [Seg(freqs: [660], seconds: 0.10, volume: 0.25), Seg(freqs: [440], seconds: 0.16, volume: 0.25)],
]

for (name, segs) in sounds {
    let url = URL(fileURLWithPath: outDir).appendingPathComponent("\(name).wav")
    try! wav(render(segs)).write(to: url)
    print("wrote \(url.path)")
}
