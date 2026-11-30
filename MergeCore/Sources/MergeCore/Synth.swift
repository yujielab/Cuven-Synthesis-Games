// Procedural sound design: every sound in the game is synthesised here (no audio
// files). Pure Swift so the waveforms can be unit-tested for clicks and clipping.

import Foundation

public enum Synth {
    public static let sampleRate: Double = 44_100

    public enum Timbre: Int, CaseIterable, Sendable {
        case musicBox, marimba, bell
    }

    public enum Effect: String, CaseIterable, Sendable {
        case drop, land, tap, tick, swap, capture, bubble, skill, overflow, hero, crown, turn, win, lose
    }

    /// Semitone offsets above C5 for successive chain steps.
    public static let pentatonic = [0, 2, 4, 7, 9, 12, 14, 16, 19, 21, 24, 26]
    public static let minorPentatonic = [0, 3, 5, 7, 10, 12, 15, 17, 19, 22, 24, 27]

    public static func scale(for timbre: Timbre) -> [Int] {
        timbre == .marimba ? minorPentatonic : pentatonic
    }

    public static func timbre(forSet set: String) -> Timbre {
        switch set {
        case "B": .marimba
        case "C": .bell
        default: .musicBox
        }
    }

    @inline(__always) static func freq(_ semitonesFromC5: Double) -> Double { 523.25 * pow(2, semitonesFromC5 / 12) }

    /// Renders `seconds` of audio, then applies a short fade-in/out (no clicks)
    /// and normalises the peak to `peak`.
    static func render(_ seconds: Double, peak: Float, _ f: (Double) -> Double) -> [Float] {
        let n = Int(seconds * sampleRate)
        var out = [Float](repeating: 0, count: n)
        for i in 0..<n { out[i] = Float(f(Double(i) / sampleRate)) }
        let fadeIn = min(Int(0.002 * sampleRate), n / 4)
        let fadeOut = min(Int(0.04 * sampleRate), n / 4)
        for i in 0..<fadeIn { out[i] *= Float(i) / Float(fadeIn) }
        for i in 0..<fadeOut { out[n - 1 - i] *= Float(i) / Float(fadeOut) }
        let m = out.reduce(Float(0)) { max($0, abs($1)) }
        if m > 0 { let g = peak / m; for i in 0..<n { out[i] *= g } }
        return out
    }

    /// Deterministic white noise in [-1, 1].
    struct Noise {
        var s: UInt64 = 0x1234_5678_9ABC
        mutating func next() -> Double {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Double(Int64(bitPattern: s) >> 11) / Double(1 << 52)
        }
    }

    /// Merge note for chain step `chain` (1-based) in a timbre.
    public static func mergeNote(chain: Int, timbre: Timbre) -> [Float] {
        let sc = scale(for: timbre)
        let semis = Double(sc[min(max(chain - 1, 0), sc.count - 1)])
        return note(freq(semis), timbre: timbre)
    }

    public static func note(_ f: Double, timbre: Timbre, length: Double? = nil) -> [Float] {
        // Long enough for each timbre's decay to fade out naturally.
        let length = length ?? (timbre == .bell ? 0.7 : timbre == .musicBox ? 0.55 : 0.45)
        return render(length, peak: 0.8) { t in
            switch timbre {
            case .musicBox:
                return exp(-t * 7) * (0.55 * sin(2 * .pi * f * t) + 0.25 * sin(2 * .pi * f * 2 * t) * exp(-t * 6)
                                      + 0.12 * sin(2 * .pi * f * 3.01 * t) * exp(-t * 14))
            case .marimba:
                return exp(-t * 9) * (0.7 * sin(2 * .pi * f * t) + 0.2 * sin(2 * .pi * f * 3.9 * t) * exp(-t * 30))
            case .bell:
                // Clear fundamental with a short, soft inharmonic shimmer (keeps the scale in tune).
                return exp(-t * 5) * (0.62 * sin(2 * .pi * f * t) + 0.14 * sin(2 * .pi * f * 2.76 * t) * exp(-t * 12)
                                      + 0.08 * sin(2 * .pi * f * 5.4 * t) * exp(-t * 20) + 0.12 * sin(2 * .pi * f * 2 * t) * exp(-t * 6))
            }
        }
    }

    /// Relative loudness of each effect (peak level).
    static func peak(_ e: Effect) -> Float {
        switch e {
        case .tap, .tick: 0.45
        case .land: 0.55
        case .swap, .drop: 0.6
        case .bubble, .overflow, .skill, .turn: 0.7
        case .capture, .crown, .lose: 0.75
        case .hero, .win: 0.8
        }
    }

    public static func effect(_ e: Effect) -> [Float] {
        var noise = Noise()
        let p = peak(e)
        switch e {
        case .drop:
            return render(0.2, peak: p) { t in exp(-t * 30) * sin(2 * .pi * (380 - 700 * t) * t) }
        case .land:
            return render(0.16, peak: p) { t in exp(-t * 45) * (0.7 * sin(2 * .pi * 140 * t) + 0.25 * noise.next()) }
        case .tap:
            return render(0.09, peak: p) { t in exp(-t * 70) * sin(2 * .pi * 1200 * t) }
        case .tick:
            return render(0.075, peak: p) { t in exp(-t * 90) * sin(2 * .pi * 1800 * t) }
        case .swap:
            return render(0.26, peak: p) { t in exp(-t * 18) * sin(2 * .pi * (600 + 900 * t) * t) }
        case .capture:
            let a = freq(7), b = freq(14)
            return render(0.55, peak: p) { t in
                let second = t >= 0.09
                let f = second ? b : a
                let tt = second ? t - 0.09 : t
                return min(tt / 0.003, 1) * exp(-tt * 9) * (0.6 * sin(2 * .pi * f * t) + 0.2 * sin(4 * .pi * f * t))
            }
        case .bubble:
            return render(0.34, peak: p) { t in exp(-t * 14) * sin(2 * .pi * (500 + 450 * sin(min(t * 9, .pi / 2))) * t) }
        case .skill:
            return render(0.75, peak: p) { t in
                min(t / 0.02, 1) * exp(-t * 5) * (0.35 * sin(2 * .pi * (300 + 750 * t) * t) + 0.12 * noise.next())
            }
        case .overflow:
            return render(0.6, peak: p) { t in exp(-t * 6) * (0.4 * sin(2 * .pi * (700 - 450 * t) * t) + 0.15 * noise.next()) }
        case .hero:
            let parts: [(Double, Double)] = [(0, 0), (4, 0.1), (7, 0.2), (12, 0.32)]
            return render(1.6, peak: p) { t in
                var v = 0.0
                for (s, start) in parts where t >= start {
                    let tt = t - start
                    let f = freq(s - 12)
                    v += min(tt / 0.01, 1) * exp(-tt * 3.5) * (0.35 * sin(2 * .pi * f * tt) + 0.12 * sin(4 * .pi * f * tt))
                }
                return v
            }
        case .crown:
            return render(1.8, peak: p) { t in arpeggio(t, [0, 4, 7, 11, 14], step: 0.07, decay: 3.5) }
        case .turn:
            return render(0.4, peak: p) { t in
                let second = t >= 0.1
                let tt = second ? t - 0.1 : t
                return min(tt / 0.003, 1) * exp(-tt * 20) * sin(2 * .pi * freq(second ? 7 : 0) * tt)
            }
        case .win:
            return render(1.9, peak: p) { t in arpeggio(t, [0, 4, 7, 12, 16, 19, 24], step: 0.09, decay: 4.5) }
        case .lose:
            return render(1.6, peak: p) { t in arpeggio(t, [-5, -9, -12, -17], step: 0.16, decay: 4.5) }
        }
    }

    static func arpeggio(_ t: Double, _ semis: [Double], step: Double, decay: Double) -> Double {
        var v = 0.0
        for (i, s) in semis.enumerated() {
            let start = Double(i) * step
            guard t >= start else { continue }
            let tt = t - start
            v += min(tt / 0.004, 1) * exp(-tt * decay) * sin(2 * .pi * freq(s) * tt)
        }
        return v
    }
}

/// Core Haptics patterns as plain data (intensity and sharpness in 0...1).
public struct HapticTap: Equatable, Sendable {
    public var time: Double
    public var intensity: Double
    public var sharpness: Double
    /// > 0 for a continuous buzz.
    public var duration: Double = 0
}

public enum HapticCurve {
    /// Merge feedback grows with the chain step.
    public static func merge(chain n: Int) -> [HapticTap] {
        let k = Double(max(n, 1) - 1)
        let i = min(0.45 + 0.1 * k, 1.0)
        let s = min(0.35 + 0.08 * k, 0.9)
        var taps = [HapticTap(time: 0, intensity: i, sharpness: s)]
        if n >= 4 { taps.append(HapticTap(time: 0.06, intensity: i * 0.7, sharpness: s)) }
        return taps
    }

    /// Landing bump; nil when too soft to bother.
    public static func land(strength: Double) -> [HapticTap]? {
        guard strength > 0.25 else { return nil }
        return [HapticTap(time: 0, intensity: min(0.25 + 0.4 * strength, 0.65), sharpness: 0.2)]
    }

    public static let capture = [HapticTap(time: 0, intensity: 0.7, sharpness: 0.8),
                                 HapticTap(time: 0.07, intensity: 0.5, sharpness: 0.9)]

    public static let skill = [HapticTap(time: 0, intensity: 0.8, sharpness: 0.5),
                               HapticTap(time: 0.08, intensity: 0.6, sharpness: 0.3),
                               HapticTap(time: 0.16, intensity: 0.4, sharpness: 0.2)]

    public static var hero: [HapticTap] {
        var t = (0..<6).map { HapticTap(time: Double($0) * 0.07, intensity: 0.4 + 0.1 * Double($0), sharpness: 0.4) }
        t.append(HapticTap(time: 0.45, intensity: 0.9, sharpness: 0.3, duration: 0.35))
        return t
    }

    /// Soft double beat for the danger heartbeat (deliberately gentler than merges).
    public static let heartbeat = [HapticTap(time: 0, intensity: 0.25, sharpness: 0.1),
                                   HapticTap(time: 0.12, intensity: 0.15, sharpness: 0.1)]

    /// Seconds between heartbeats for danger level 0...1 (faster as danger rises).
    public static func heartbeatInterval(danger: Double) -> Double {
        0.83 - 0.3 * min(max(danger, 0), 1)
    }
}
