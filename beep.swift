// Un bip leggero quando un agente comincia ad aspettare te.
//
// Due note (La e Re) come nel video di lancio, calcolate qui: nessun file audio.
// Suona una volta per attesa e segue il volume del Mac.

import Cocoa

final class WaitBeep {
    private static let key = "bipAttesa"
    static var isEnabled: Bool {
        get { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
    static let minGap: TimeInterval = 10     // più agenti insieme: un bip solo

    private var known: Set<String>?          // chi aspettava all'ultima lettura; nil: appena avviata
    private var lastPlayed = Date.distantPast
    private let play: () -> Void

    init(play: @escaping () -> Void = WaitBeep.playSound) { self.play = play }

    func update(_ agents: [Agent], now: Date = Date()) {
        let waiting = agents.filter { $0.isWaiting }
        let ids = Set(waiting.map(Self.id))
        defer { known = ids }
        // All'avvio non suona per chi aspettava già.
        guard let known, let new = waiting.first(where: { !known.contains(Self.id($0)) }) else { return }
        guard Self.isEnabled, now.timeIntervalSince(lastPlayed) >= Self.minGap else { return }
        lastPlayed = now
        log(tr("bip: \(new.source) aspetta te", "beep: \(new.source) needs you"))
        play()
    }

    private static func id(_ a: Agent) -> String { a.source + "|" + (a.hostSessionId ?? a.openLink ?? a.name) }

    // MARK: Suono

    private static let sound = NSSound(data: wav())
    static func playSound() {
        guard let sound else { return }
        sound.stop()
        sound.play()
    }

    /// WAV mono a 44,1 kHz: due note da campanello che si spengono piano.
    static func wav() -> Data {
        let rate = 44_100.0, count = Int(rate * 1.7)
        func bell(_ f: Double, _ t: Double, _ decay: Double) -> Double {
            guard t >= 0 else { return 0 }
            let w = 2 * Double.pi * f * t
            return (sin(w) + 0.35 * sin(2.01 * w) + 0.12 * sin(3.9 * w)) * exp(-t * decay) * min(1, t / 0.004)
        }
        var pcm = Data(capacity: count * 2)
        for i in 0..<count {
            let t = Double(i) / rate, end = min(1, Double(count - i) / 2_000)
            let v = 0.14 * (bell(880, t, 6) + bell(1174.7, t - 0.44, 5)) * end
            withUnsafeBytes(of: Int16(max(-1, min(1, v)) * 32_767).littleEndian) { pcm.append(contentsOf: $0) }
        }
        var d = Data()
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        d.append(contentsOf: Array("RIFF".utf8)); u32(36 + pcm.count); d.append(contentsOf: Array("WAVEfmt ".utf8))
        u32(16); u16(1); u16(1); u32(Int(rate)); u32(Int(rate) * 2); u16(2); u16(16)
        d.append(contentsOf: Array("data".utf8)); u32(pcm.count); d.append(pcm)
        return d
    }
}
