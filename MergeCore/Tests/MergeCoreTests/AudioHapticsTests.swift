import Foundation
import XCTest
@testable import MergeCore

final class AudioTests: XCTestCase {
    var allSounds: [(String, [Float])] {
        var out: [(String, [Float])] = Synth.Effect.allCases.map { ($0.rawValue, Synth.effect($0)) }
        for t in Synth.Timbre.allCases {
            for chain in 1...12 { out.append(("note-\(t)-\(chain)", Synth.mergeNote(chain: chain, timbre: t))) }
        }
        return out
    }

    func testNoClippingClicksOrSilence() {
        for (name, s) in allSounds {
            XCTAssertFalse(s.isEmpty, name)
            XCTAssertFalse(s.contains { $0.isNaN || $0.isInfinite }, "\(name) has NaN")
            let peak = s.map(abs).max() ?? 0
            XCTAssertLessThanOrEqual(peak, 0.95, "\(name) clips")
            XCTAssertGreaterThanOrEqual(peak, 0.1, "\(name) is nearly silent")
            XCTAssertLessThan(abs(s[0]), 0.02, "\(name) starts with a click")
            let tail = s.suffix(64).map(abs).max() ?? 0
            XCTAssertLessThan(tail, 0.02, "\(name) ends with a click")
            // No single-sample jumps big enough to be heard as a pop.
            var maxJump: Float = 0
            for i in 1..<s.count { maxJump = max(maxJump, abs(s[i] - s[i - 1])) }
            XCTAssertLessThan(maxJump, 0.6, "\(name) has a discontinuity")
        }
    }

    func testSoundsDecayNaturallyBeforeTheEnd() {
        // The last 10 % (before the final fade) must be far quieter than the loudest part,
        // so nothing is audibly cut off.
        for (name, s) in allSounds {
            let w = max(1, s.count / 10)
            func rms(_ a: ArraySlice<Float>) -> Double { (a.reduce(0.0) { $0 + Double($1 * $1) } / Double(a.count)).squareRoot() }
            var loudest = 0.0
            var i = 0
            while i + w <= s.count { loudest = max(loudest, rms(s[i..<(i + w)])); i += w / 2 }
            let fade = min(Int(0.04 * Synth.sampleRate), s.count / 4)   // same as Synth.render
            let end = max(w, s.count - fade)
            let tail = rms(s[(end - w)..<end])
            let db = 20 * log10(max(tail, 1e-9) / max(loudest, 1e-9))
            XCTAssertLessThan(db, -24, "\(name) is still ringing at its end (\(Int(db)) dB)")
        }
    }

    func testLoudnessIsBalanced() {
        // RMS over the first 120 ms: nothing should be much louder than a merge note.
        func rms(_ s: [Float]) -> Double {
            let n = min(s.count, Int(0.12 * Synth.sampleRate))
            return (s.prefix(n).reduce(0.0) { $0 + Double($1 * $1) } / Double(n)).squareRoot()
        }
        let reference = rms(Synth.mergeNote(chain: 1, timbre: .musicBox))
        for (name, s) in allSounds {
            let r = rms(s)
            XCTAssertLessThan(r, reference * 2.2, "\(name) too loud (\(r) vs \(reference))")
            XCTAssertGreaterThan(r, reference * 0.08, "\(name) too quiet (\(r) vs \(reference))")
        }
    }

    func testChainNotesRiseInPitch() {
        // Fundamental via autocorrelation over 5-85 ms (robust to inharmonic partials).
        func pitch(_ s: [Float]) -> Double {
            let sr = Synth.sampleRate
            let a = Int(0.005 * sr), b = Int(0.085 * sr)
            let minLag = Int(sr / 3000), maxLag = Int(sr / 200)
            var rs = [Double](repeating: 0, count: maxLag + 2)
            for lag in minLag...(maxLag + 1) {
                var r = 0.0
                for i in a..<b { r += Double(s[i]) * Double(s[i + lag]) }
                rs[lag] = r
            }
            let top = rs[minLag...maxLag].max() ?? 0
            // First local maximum close to the global one (avoids octave errors).
            for lag in (minLag + 1)...maxLag where rs[lag] >= 0.85 * top && rs[lag] >= rs[lag - 1] && rs[lag] >= rs[lag + 1] {
                return sr / Double(lag)
            }
            return 0
        }
        for t in Synth.Timbre.allCases {
            let ps = (1...8).map { pitch(Synth.mergeNote(chain: $0, timbre: t)) }
            for k in 1..<ps.count {
                XCTAssertGreaterThan(ps[k], ps[k - 1] * 1.02, "\(t) chain \(k + 1) not higher: \(ps)")
            }
            // First note is near C5 (523 Hz).
            XCTAssertEqual(ps[0], 523, accuracy: 15, "\(t)")
        }
    }

    func testRenderWavsForInspection() throws {
        guard let dir = ProcessInfo.processInfo.environment["WAV_DIR"] else { throw XCTSkip("set WAV_DIR") }
        let music = Synth.Timbre.allCases.map { ("music-\($0)", Synth.music($0)) }
        for (name, s) in allSounds + music {
            var data = Data()
            func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
            func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
            let pcm = s.map { Int16(max(-1, min(1, $0)) * 32767) }
            data.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count * 2))
            data.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1)
            u32(UInt32(Synth.sampleRate)); u32(UInt32(Synth.sampleRate) * 2); u16(2); u16(16)
            data.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count * 2))
            for v in pcm { u16(UInt16(bitPattern: v)) }
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).wav"))
        }
    }
}

final class HapticTests: XCTestCase {
    func allTaps() -> [[HapticTap]] {
        var out = (1...12).map { HapticCurve.merge(chain: $0) }
        out += [HapticCurve.capture, HapticCurve.skill, HapticCurve.hero, HapticCurve.heartbeat]
        out += [0.3, 0.6, 1.0].compactMap { HapticCurve.land(strength: $0) }
        return out
    }

    func testValuesInRange() {
        for pattern in allTaps() {
            for t in pattern {
                XCTAssert((0...1).contains(t.intensity) && (0...1).contains(t.sharpness), "\(t)")
                XCTAssertGreaterThanOrEqual(t.time, 0)
                XCTAssertGreaterThanOrEqual(t.duration, 0)
            }
            XCTAssertEqual(pattern.map(\.time), pattern.map(\.time).sorted(), "taps out of order")
        }
    }

    func testMergeEscalatesAndCaps() {
        let peaks = (1...12).map { HapticCurve.merge(chain: $0).map(\.intensity).max()! }
        for k in 1..<peaks.count { XCTAssertGreaterThanOrEqual(peaks[k], peaks[k - 1]) }
        XCTAssertLessThan(peaks[0], peaks[5])
        XCTAssertEqual(peaks.last, 1.0)
        XCTAssertEqual(HapticCurve.merge(chain: 3).count, 1)
        XCTAssertEqual(HapticCurve.merge(chain: 4).count, 2, "big chains get a double tap")
    }

    func testHeartbeatIsGentleAndSpeedsUp() {
        let beat = HapticCurve.heartbeat.map(\.intensity).max()!
        XCTAssertLessThan(beat, HapticCurve.merge(chain: 1)[0].intensity)
        XCTAssertGreaterThan(HapticCurve.heartbeatInterval(danger: 0), HapticCurve.heartbeatInterval(danger: 1))
        XCTAssertNil(HapticCurve.land(strength: 0.1), "tiny bumps are not felt")
    }
}

final class MusicTests: XCTestCase {
    func testMusicLoopsSeamlesslyWithoutClicks() {
        for t in Synth.Timbre.allCases {
            let s = Synth.music(t)
            XCTAssertEqual(Double(s.count) / Synth.sampleRate, Synth.song(t).seconds, accuracy: 0.01)
            XCTAssertGreaterThan(Synth.song(t).seconds, 15, "\(t) loop too short to stay pleasant")
            XCTAssertFalse(s.contains { $0.isNaN || $0.isInfinite }, "\(t)")
            let peak = s.map(abs).max() ?? 0
            XCTAssertLessThanOrEqual(peak, 0.61, "\(t)")
            XCTAssertGreaterThan(peak, 0.3, "\(t)")
            // The jump across the loop point must be as small as any other sample step.
            XCTAssertLessThan(abs(s[0] - s[s.count - 1]), 0.05, "\(t) has an audible loop seam")
            var maxJump: Float = 0
            for i in 1..<s.count { maxJump = max(maxJump, abs(s[i] - s[i - 1])) }
            XCTAssertLessThan(maxJump, 0.2, "\(t) has a click")
        }
    }

    func testMelodyIsSingableAndInKey() {
        for t in Synth.Timbre.allCases {
            let song = Synth.song(t)
            let scale = Set(Synth.scale(for: t).map { (($0 % 12) + 12) % 12 })
            XCTAssertEqual(song.arp.count, 8)
            var lastEnd = -1
            for n in song.melody {
                let pc = ((n.semi % 12) + 12) % 12
                XCTAssert(scale.contains(pc), "\(t) bar \(n.bar): note \(n.semi) is outside the merge scale")
                XCTAssert(n.bar < song.bars && n.slot >= 0 && n.length > 0 && n.slot + n.length <= 8, "\(t) note leaves its bar")
                let start = n.bar * 8 + n.slot
                XCTAssertGreaterThanOrEqual(start, lastEnd, "\(t) bar \(n.bar): overlapping melody notes")
                lastEnd = start + n.length
                // No semitone rub against the bar's chord.
                let c = song.chords[n.bar]
                for tone in [c.root, c.root + (c.minor ? 3 : 4), c.root + 7].map({ $0 % 12 }) {
                    let d = abs(pc - tone)
                    XCTAssert(d != 1 && d != 11, "\(t) bar \(n.bar): note \(pc) rubs against chord tone \(tone)")
                }
                XCTAssert((-5...19).contains(n.semi), "\(t) melody leaves its comfortable range")
            }
            XCTAssertEqual(lastEnd, song.bars * 8, "\(t) melody should fill the loop to its end")
        }
    }

    func testMusicSitsUnderTheMergeChimes() {
        func rms(_ s: ArraySlice<Float>) -> Double { (s.reduce(0.0) { $0 + Double($1 * $1) } / Double(s.count)).squareRoot() }
        for t in Synth.Timbre.allCases {
            let music = Synth.music(t)
            let chime = Synth.mergeNote(chain: 1, timbre: t)
            let chimeRMS = rms(chime.prefix(Int(0.12 * Synth.sampleRate)))
            XCTAssertLessThan(rms(music[...]), chimeRMS, "\(t) music would mask the merge chimes")
            // Steady: no bar much louder than the others.
            let barLen = music.count / Synth.song(t).bars
            let bars = (0..<Synth.song(t).bars).map { rms(music[($0 * barLen)..<(($0 + 1) * barLen)]) }
            XCTAssertLessThan(bars.max()! / bars.min()!, 2.0, "\(t) loudness jumps between bars: \(bars)")
        }
    }
}
