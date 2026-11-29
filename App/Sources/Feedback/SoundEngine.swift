import AVFoundation
import Foundation

/// All sounds are synthesised at launch (no audio files): soft pops, a pentatonic
/// merge scale per character set, and short jingles.
final class SoundEngine {
    static let shared = SoundEngine()

    var enabled = true

    enum Timbre: Int, CaseIterable {
        case musicBox, marimba, bell
    }

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private let format: AVAudioFormat
    private var notes: [Timbre: [AVAudioPCMBuffer]] = [:]
    private var sfx: [String: AVAudioPCMBuffer] = [:]
    private var started = false
    private var lastPlay: [String: TimeInterval] = [:]

    static let sampleRate: Double = 44_100
    /// Semitone offsets above C5 for successive chain steps (major pentatonic).
    static let pentatonic = [0, 2, 4, 7, 9, 12, 14, 16, 19, 21, 24, 26]
    static let minorPentatonic = [0, 3, 5, 7, 10, 12, 15, 17, 19, 22, 24, 27]

    private init() {
        format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)!
        for _ in 0..<10 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        engine.mainMixerNode.outputVolume = 0.8
        buildSounds()
    }

    func start() {
        guard !started else { return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            for p in players { p.play() }
            started = true
        } catch {
            started = false
        }
    }

    private func play(_ buffer: AVAudioPCMBuffer?, key: String, minGap: TimeInterval = 0.03, volume: Float = 1) {
        guard enabled, let buffer else { return }
        if !started || !engine.isRunning { started = false; start() }
        guard started else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPlay[key], now - last < minGap { return }
        lastPlay[key] = now
        let p = players[nextPlayer]
        nextPlayer = (nextPlayer + 1) % players.count
        p.volume = volume
        p.scheduleBuffer(buffer, at: nil, options: .interrupts, completionHandler: nil)
        if !p.isPlaying { p.play() }
    }

    static func timbre(for set: String) -> Timbre {
        switch set {
        case "B": .marimba
        case "C": .bell
        default: .musicBox
        }
    }

    // MARK: Public cues

    /// Merge note: pitch rises with the chain step.
    func merge(chain: Int, set: String) {
        let t = Self.timbre(for: set)
        let list = notes[t] ?? []
        guard !list.isEmpty else { return }
        let idx = min(max(chain - 1, 0), list.count - 1)
        play(list[idx], key: "merge\(idx)", minGap: 0.05, volume: 0.9)
    }

    func drop() { play(sfx["drop"], key: "drop", volume: 0.7) }
    func land(strength: Double) { play(sfx["land"], key: "land", minGap: 0.07, volume: Float(0.25 + 0.5 * strength)) }
    func capture() { play(sfx["capture"], key: "capture", minGap: 0.08) }
    func skill() { play(sfx["skill"], key: "skill", minGap: 0.1) }
    func hero() { play(sfx["hero"], key: "hero", minGap: 0.5) }
    func bubble() { play(sfx["bubble"], key: "bubble", minGap: 0.08) }
    func overflow() { play(sfx["overflow"], key: "overflow", minGap: 0.2) }
    func tick() { play(sfx["tick"], key: "tick", minGap: 0.2, volume: 0.5) }
    func swap() { play(sfx["swap"], key: "swap", minGap: 0.05, volume: 0.6) }
    func tap() { play(sfx["tap"], key: "tap", minGap: 0.05, volume: 0.5) }
    func win() { play(sfx["win"], key: "win", minGap: 1) }
    func lose() { play(sfx["lose"], key: "lose", minGap: 1) }
    func crown() { play(sfx["crown"], key: "crown", minGap: 0.5) }
    func yourTurn() { play(sfx["turn"], key: "turn", minGap: 0.5, volume: 0.6) }

    // MARK: Synthesis

    private func buffer(seconds: Double, _ sample: (Double) -> Double) -> AVAudioPCMBuffer? {
        let frames = AVAudioFrameCount(seconds * Self.sampleRate)
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = frames
        for i in 0..<Int(frames) {
            let t = Double(i) / Self.sampleRate
            data[i] = Float(max(-1, min(1, sample(t))))
        }
        return buf
    }

    private static func freq(semitonesFromC5 s: Double) -> Double { 523.25 * pow(2, s / 12) }

    private func tone(_ f: Double, timbre: Timbre, length: Double = 0.45) -> AVAudioPCMBuffer? {
        buffer(seconds: length) { t in
            let attack = min(t / 0.004, 1)
            switch timbre {
            case .musicBox:
                let env = attack * exp(-t * 7)
                return env * (0.55 * sin(2 * .pi * f * t) + 0.25 * sin(2 * .pi * f * 2 * t) * exp(-t * 6)
                              + 0.12 * sin(2 * .pi * f * 3.01 * t) * exp(-t * 14)) * 0.8
            case .marimba:
                let env = attack * exp(-t * 9)
                return env * (0.7 * sin(2 * .pi * f * t) + 0.2 * sin(2 * .pi * f * 3.9 * t) * exp(-t * 30)) * 0.85
            case .bell:
                let env = attack * exp(-t * 5)
                return env * (0.5 * sin(2 * .pi * f * t) + 0.3 * sin(2 * .pi * f * 2.76 * t) * exp(-t * 4)
                              + 0.15 * sin(2 * .pi * f * 5.4 * t) * exp(-t * 9)) * 0.75
            }
        }
    }

    private func buildSounds() {
        for t in Timbre.allCases {
            let scale = t == .marimba ? Self.minorPentatonic : Self.pentatonic
            notes[t] = scale.compactMap { tone(Self.freq(semitonesFromC5: Double($0)), timbre: t) }
        }
        var seed: UInt64 = 0x1234_5678
        func noise() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(Int64(bitPattern: seed >> 11) % 1_000_000) / 1_000_000
        }
        sfx["drop"] = buffer(seconds: 0.12) { t in
            let f = 380 - 1400 * t
            return exp(-t * 30) * sin(2 * .pi * f * t) * 0.6
        }
        sfx["land"] = buffer(seconds: 0.1) { t in
            exp(-t * 45) * (0.6 * sin(2 * .pi * 140 * t) + 0.25 * noise())
        }
        sfx["tap"] = buffer(seconds: 0.06) { t in exp(-t * 70) * sin(2 * .pi * 1200 * t) * 0.4 }
        sfx["tick"] = buffer(seconds: 0.05) { t in exp(-t * 90) * sin(2 * .pi * 1800 * t) * 0.5 }
        sfx["swap"] = buffer(seconds: 0.14) { t in
            let f = 600 + 1800 * t
            return exp(-t * 18) * sin(2 * .pi * f * t) * 0.45
        }
        sfx["capture"] = buffer(seconds: 0.35) { t in
            let a = Self.freq(semitonesFromC5: 7), b = Self.freq(semitonesFromC5: 14)
            let f = t < 0.09 ? a : b
            let tt = t < 0.09 ? t : t - 0.09
            return min(tt / 0.003, 1) * exp(-tt * 9) * (0.6 * sin(2 * .pi * f * t) + 0.2 * sin(4 * .pi * f * t))
        }
        sfx["bubble"] = buffer(seconds: 0.25) { t in
            let f = 500 + 900 * sin(min(t * 9, .pi / 2))
            return exp(-t * 14) * sin(2 * .pi * f * t) * 0.5
        }
        sfx["skill"] = buffer(seconds: 0.5) { t in
            let f = 300 + 1500 * t
            return min(t / 0.02, 1) * exp(-t * 5) * (0.35 * sin(2 * .pi * f * t) + 0.12 * noise())
        }
        sfx["overflow"] = buffer(seconds: 0.45) { t in
            let f = 700 - 900 * t
            return exp(-t * 6) * (0.4 * sin(2 * .pi * f * t) + 0.15 * noise())
        }
        let fanfare: [(Double, Double)] = [(0, 0), (4, 0.1), (7, 0.2), (12, 0.32)]
        sfx["hero"] = buffer(seconds: 1.0) { t in
            var v = 0.0
            for (s, start) in fanfare where t >= start {
                let tt = t - start
                let f = Self.freq(semitonesFromC5: s - 12)
                v += min(tt / 0.01, 1) * exp(-tt * 3.5) * (0.35 * sin(2 * .pi * f * tt) + 0.12 * sin(4 * .pi * f * tt))
            }
            return v * 0.8
        }
        sfx["crown"] = buffer(seconds: 1.2) { t in
            var v = 0.0
            for (i, s) in [0.0, 4, 7, 11, 14].enumerated() {
                let start = Double(i) * 0.07
                guard t >= start else { continue }
                let tt = t - start
                v += exp(-tt * 3) * sin(2 * .pi * Self.freq(semitonesFromC5: s) * tt) * 0.25
            }
            return v
        }
        sfx["turn"] = buffer(seconds: 0.3) { t in
            let f = t < 0.1 ? Self.freq(semitonesFromC5: 0) : Self.freq(semitonesFromC5: 7)
            return exp(-(t.truncatingRemainder(dividingBy: 0.1)) * 20) * sin(2 * .pi * f * t) * 0.45
        }
        sfx["win"] = buffer(seconds: 1.4) { t in
            var v = 0.0
            for (i, s) in [0.0, 4, 7, 12, 16, 19, 24].enumerated() {
                let start = Double(i) * 0.09
                guard t >= start else { continue }
                let tt = t - start
                v += exp(-tt * 4) * sin(2 * .pi * Self.freq(semitonesFromC5: s) * tt) * 0.22
            }
            return v
        }
        sfx["lose"] = buffer(seconds: 1.0) { t in
            var v = 0.0
            for (i, s) in [7.0, 3, 0, -5].enumerated() {
                let start = Double(i) * 0.16
                guard t >= start else { continue }
                let tt = t - start
                v += exp(-tt * 4) * sin(2 * .pi * Self.freq(semitonesFromC5: s - 12) * tt) * 0.3
            }
            return v
        }
    }
}
