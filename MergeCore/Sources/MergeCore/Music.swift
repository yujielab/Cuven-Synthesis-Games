// Background music: one short, seamlessly looping lullaby per character set,
// synthesised like every other sound (no audio files). Each melody uses only the
// notes of its set's merge scale, so merge chimes always sound in key over it.

import Foundation

extension Synth {
    public struct Song: Sendable {
        public struct Chord: Sendable {
            /// Root as semitones above C (0...11).
            public var root: Int
            public var minor: Bool
        }

        /// A melody note on the eighth-note grid. `semi` is relative to C5.
        public struct Note: Sendable {
            public var bar: Int
            public var slot: Int
            public var semi: Int
            public var length: Int
        }

        public var bpm: Double
        /// One chord per bar.
        public var chords: [Chord]
        public var melody: [Note]
        /// Arpeggio pattern per eighth slot: index into [root, third, fifth, octave], or nil.
        public var arp: [Int?]
        /// Bass on beat 3 as well as beat 1.
        public var walkingBass: Bool

        public var bars: Int { chords.count }
        public var slotSeconds: Double { 60 / bpm / 2 }
        public var seconds: Double { Double(bars * 8) * slotSeconds }
    }

    public static func song(_ timbre: Timbre) -> Song {
        typealias N = Song.Note
        func bar(_ b: Int, _ notes: [(Int, Int, Int)]) -> [N] { notes.map { N(bar: b, slot: $0.0, semi: $0.1, length: $0.2) } }
        switch timbre {
        case .musicBox:
            // C – Am – F – G, a gentle music-box lullaby.
            let C = Song.Chord(root: 0, minor: false), Am = Song.Chord(root: 9, minor: true)
            let F = Song.Chord(root: 5, minor: false), G = Song.Chord(root: 7, minor: false)
            return Song(bpm: 92, chords: [C, C, Am, Am, F, F, G, G],
                        melody: bar(0, [(0, 4, 2), (2, 7, 2), (4, 9, 2), (6, 7, 2)])
                            + bar(1, [(0, 4, 3), (3, 2, 1), (4, 0, 4)])
                            + bar(2, [(0, 0, 2), (2, 4, 2), (4, 9, 3), (7, 7, 1)])
                            + bar(3, [(0, 4, 6), (6, 2, 2)])
                            + bar(4, [(0, 0, 2), (2, 2, 2), (4, 9, 2), (6, 12, 2)])
                            + bar(5, [(0, 9, 3), (3, 7, 1), (4, 0, 4)])
                            + bar(6, [(0, 2, 2), (2, 7, 2), (4, 14, 2), (6, 9, 2)])
                            + bar(7, [(0, 9, 3), (3, 7, 1), (4, 2, 4)]),
                        arp: [nil, 1, 2, 3, nil, 2, 1, 2], walkingBass: true)
        case .marimba:
            // Cm – Ab – Eb – Bb, bouncy and a little mischievous.
            let Cm = Song.Chord(root: 0, minor: true), Ab = Song.Chord(root: 8, minor: false)
            let Eb = Song.Chord(root: 3, minor: false), Bb = Song.Chord(root: 10, minor: false)
            return Song(bpm: 100, chords: [Cm, Cm, Ab, Ab, Eb, Eb, Bb, Bb],
                        melody: bar(0, [(0, 7, 1), (1, 10, 1), (2, 12, 2), (4, 10, 1), (5, 7, 1), (6, 5, 2)])
                            + bar(1, [(0, 3, 2), (2, 5, 1), (3, 7, 1), (4, 0, 4)])
                            + bar(2, [(0, 0, 2), (2, 3, 2), (4, 3, 1), (5, 5, 1), (6, 3, 2)])
                            + bar(3, [(0, 0, 6), (6, 10, 2)])
                            + bar(4, [(0, 10, 2), (2, 7, 2), (4, 3, 2), (6, 7, 2)])
                            + bar(5, [(0, 10, 1), (1, 12, 1), (2, 15, 2), (4, 10, 4)])
                            + bar(6, [(0, 5, 2), (2, 10, 2), (4, 17, 2), (6, 12, 2)])
                            + bar(7, [(0, 10, 2), (2, 5, 2), (4, 5, 4)]),
                        arp: [nil, 2, 1, 2, nil, 2, 3, 2], walkingBass: true)
        case .bell:
            // C – Em – F – C – Am – Em – F – G, slow and dreamy.
            let C = Song.Chord(root: 0, minor: false), Em = Song.Chord(root: 4, minor: true)
            let F = Song.Chord(root: 5, minor: false), Am = Song.Chord(root: 9, minor: true)
            let G = Song.Chord(root: 7, minor: false)
            return Song(bpm: 76, chords: [C, Em, F, C, Am, Em, F, G],
                        melody: bar(0, [(0, 7, 4), (4, 4, 4)])
                            + bar(1, [(0, 4, 2), (2, 7, 2), (4, 16, 4)])
                            + bar(2, [(0, 9, 4), (4, 12, 4)])
                            + bar(3, [(0, 7, 4), (4, 0, 4)])
                            + bar(4, [(0, 9, 2), (2, 12, 2), (4, 16, 4)])
                            + bar(5, [(0, 16, 4), (4, 7, 4)])
                            + bar(6, [(0, 9, 2), (2, 7, 2), (4, 0, 4)])
                            + bar(7, [(0, 7, 2), (2, 9, 2), (4, 2, 4)]),
                        arp: [nil, nil, 1, 2, nil, nil, 3, 2], walkingBass: false)
        }
    }

    /// Renders one loop of a set's music. Note tails wrap around to the start, so the
    /// buffer can be played on repeat without a seam.
    public static func music(_ timbre: Timbre) -> [Float] {
        let song = song(timbre)
        let slot = song.slotSeconds
        let n = Int((song.seconds * sampleRate).rounded())
        var mix = [Double](repeating: 0, count: n)

        func add(at seconds: Double, length: Double, _ voice: (Double) -> Double) {
            let start = Int(seconds * sampleRate)
            let count = Int(length * sampleRate)
            let release = min(Int(0.05 * sampleRate), count / 3)
            for i in 0..<count {
                let t = Double(i) / sampleRate
                var v = voice(t)
                // Smooth attack and release: no clicks at note boundaries.
                v *= min(t / 0.006, 1)
                let left = count - i
                if left < release { v *= Double(left) / Double(release) }
                mix[(start + i) % n] += v
            }
        }

        for (b, chord) in song.chords.enumerated() {
            let barStart = Double(b * 8) * slot
            let third = chord.minor ? 3 : 4
            // Bass: root (and fifth) around C3, with harmonics so phone speakers carry it.
            let bassRoot = 130.81 * pow(2, Double(chord.root > 7 ? chord.root - 12 : chord.root) / 12)
            let fifth: Double = pow(2.0, 7.0 / 12.0)
            let bassNotes: [(Int, Double)] = song.walkingBass ? [(0, 1.0), (4, fifth)] : [(0, 1.0)]
            for (s, ratio) in bassNotes {
                let f = bassRoot * ratio
                let len = Double(song.walkingBass ? 4 : 8) * slot + 0.3
                add(at: barStart + Double(s) * slot, length: len) { (t: Double) -> Double in
                    partial(0.13, f, t, decay: 2.2) + partial(0.09, f * 2, t, decay: 3.5) + partial(0.05, f * 3, t, decay: 6)
                }
            }
            // Broken-chord arpeggio around C4.
            let arpRoot = chord.root > 6 ? chord.root - 12 : chord.root
            let tones = [arpRoot, arpRoot + third, arpRoot + 7, arpRoot + 12]
            for (s, idx) in song.arp.enumerated() {
                guard let idx else { continue }
                let f = 261.63 * pow(2, Double(tones[idx]) / 12)
                add(at: barStart + Double(s) * slot, length: 0.7) { (t: Double) -> Double in
                    partial(0.11, f, t, decay: 6) + partial(0.04, f * 2, t, decay: 11)
                }
            }
        }
        // Melody in the set's own timbre, softer than the merge chimes that play over it.
        for note in song.melody {
            let f = freq(Double(note.semi))
            let at = Double(note.bar * 8 + note.slot) * slot
            let len = Double(note.length) * slot + (timbre == .bell ? 0.9 : 0.4)
            add(at: at, length: len) { (t: Double) -> Double in 0.32 * voice(f, timbre, t) }
        }

        let peak = mix.reduce(0.0) { max($0, abs($1)) }
        let gain = peak > 0 ? 0.6 / peak : 0
        return mix.map { Float($0 * gain) }
    }
}
