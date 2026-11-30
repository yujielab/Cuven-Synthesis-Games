import AVFoundation
import Foundation
import MergeCore

/// All sounds are synthesised at launch (no audio files): soft pops, a pentatonic
/// merge scale per character set, and short jingles.
final class SoundEngine {
    static let shared = SoundEngine()

    var enabled = true

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private let format: AVAudioFormat
    private var notes: [Synth.Timbre: [AVAudioPCMBuffer]] = [:]
    private var sfx: [String: AVAudioPCMBuffer] = [:]
    private var started = false
    private var lastPlay: [String: TimeInterval] = [:]

    static let sampleRate: Double = Synth.sampleRate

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


    // MARK: Public cues

    /// Merge note: pitch rises with the chain step.
    func merge(chain: Int, set: String) {
        let t = Synth.timbre(forSet: set)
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

    // MARK: Synthesis (waveforms come from MergeCore.Synth, which is unit-tested)

    private func buffer(_ samples: [Float]) -> AVAudioPCMBuffer? {
        guard let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let data = buf.floatChannelData?[0] else { return nil }
        buf.frameLength = AVAudioFrameCount(samples.count)
        for i in 0..<samples.count { data[i] = samples[i] }
        return buf
    }

    private func buildSounds() {
        for t in Synth.Timbre.allCases {
            notes[t] = (1...12).compactMap { buffer(Synth.mergeNote(chain: $0, timbre: t)) }
        }
        for e in Synth.Effect.allCases {
            sfx[e.rawValue] = buffer(Synth.effect(e))
        }
    }
}
