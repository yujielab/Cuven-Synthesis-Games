import AVFoundation
import Foundation
import MergeCore

/// All sounds are synthesised at launch (no audio files): soft pops, a pentatonic
/// merge scale per character set, short jingles, and a looping lullaby per set.
final class SoundEngine {
    static let shared = SoundEngine()

    var enabled = true {
        didSet { if enabled != oldValue { idleIfSilent() } }
    }
    /// Background music (separate from sound effects).
    var musicEnabled = true {
        didSet { if musicEnabled != oldValue { updateMusic(); idleIfSilent() } }
    }

    private let engine = AVAudioEngine()
    private var players: [AVAudioPlayerNode] = []
    private var nextPlayer = 0
    private let format: AVAudioFormat
    private var notes: [Synth.Timbre: [AVAudioPCMBuffer]] = [:]
    private var sfx: [String: AVAudioPCMBuffer] = [:]
    private var started = false
    private var lastPlay: [String: TimeInterval] = [:]
    private var lastStartAttempt: TimeInterval = -10

    private let musicPlayer = AVAudioPlayerNode()
    private let musicVolume: Float = 0.3
    private var wantedMusic: Synth.Timbre?
    private var playingMusic: Synth.Timbre?
    private var musicCache: [Synth.Timbre: AVAudioPCMBuffer] = [:]
    private var rendering: Set<Synth.Timbre> = []
    /// Music volume = musicVolume × fadeLevel × duckLevel. Fades (start, stop, set
    /// changes) and ducks (under jingles) ramp independently, so neither cancels the other.
    private var fadeLevel: Float = 0
    private var duckLevel: Float = 1
    private var fadeToken = 0
    private var duckToken = 0
    private var observers: [NSObjectProtocol] = []

    static let sampleRate: Double = Synth.sampleRate

    private init() {
        format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 1)!
        for _ in 0..<10 {
            let p = AVAudioPlayerNode()
            engine.attach(p)
            engine.connect(p, to: engine.mainMixerNode, format: format)
            players.append(p)
        }
        engine.attach(musicPlayer)
        engine.connect(musicPlayer, to: engine.mainMixerNode, format: format)
        musicPlayer.volume = 0
        engine.mainMixerNode.outputVolume = 0.8
        buildSounds()
        observeSession()
    }

    /// Called at launch and whenever the app becomes active.
    func start() {
        // Sound and music both off: leave the audio hardware alone.
        guard enabled || musicEnabled else { return }
        guard !started || !engine.isRunning else {
            // Back from the background: the player may have started their own music
            // meanwhile (the silence hint is only posted to the foreground app).
            updateMusic()
            return
        }
        do {
            try AVAudioSession.sharedInstance().setCategory(.ambient, mode: .default, options: [.mixWithOthers])
            try AVAudioSession.sharedInstance().setActive(true)
            try engine.start()
            for p in players { p.play() }
            started = true
            // A stopped engine drops scheduled buffers: start the loop again.
            playingMusic = nil
            updateMusic()
        } catch {
            started = false
        }
    }

    /// Restarts after interruptions (calls, Siri), route changes (headphones) and when
    /// another app starts or stops playing music.
    private func observeSession() {
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { _ in
            MainActor.assumeIsolated { SoundEngine.shared.started = false; SoundEngine.shared.start() }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { note in
            let ended = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.ended.rawValue
            MainActor.assumeIsolated { if ended { SoundEngine.shared.started = false; SoundEngine.shared.start() } }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.silenceSecondaryAudioHintNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SoundEngine.shared.updateMusic() }
        })
    }

    /// Sound and music both off: stop the audio hardware instead of mixing silence.
    private func idleIfSilent() {
        guard !enabled, !musicEnabled, engine.isRunning else { return }
        engine.pause()
    }

    private func play(_ buffer: AVAudioPCMBuffer?, key: String, minGap: TimeInterval = 0.03, volume: Float = 1) {
        guard enabled, let buffer else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if let last = lastPlay[key], now - last < minGap { return }
        if !started || !engine.isRunning {
            // Restarting goes through the audio server and can block (e.g. during a phone call):
            // while it keeps failing, retry at most once a second.
            guard now - lastStartAttempt > 1 else { return }
            lastStartAttempt = now
            started = false
            start()
        }
        guard started else { return }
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
    func hero() { duckMusic(1.8); play(sfx["hero"], key: "hero", minGap: 0.5) }
    func bubble() { play(sfx["bubble"], key: "bubble", minGap: 0.08) }
    func overflow() { play(sfx["overflow"], key: "overflow", minGap: 0.2) }
    func tick() { play(sfx["tick"], key: "tick", minGap: 0.2, volume: 0.5) }
    func swap() { play(sfx["swap"], key: "swap", minGap: 0.05, volume: 0.6) }
    func tap() { play(sfx["tap"], key: "tap", minGap: 0.05, volume: 0.5) }
    func win() { duckMusic(2.2); play(sfx["win"], key: "win", minGap: 1) }
    func lose() { duckMusic(2.0); play(sfx["lose"], key: "lose", minGap: 1) }
    func crown() { duckMusic(2.0); play(sfx["crown"], key: "crown", minGap: 0.5) }
    func yourTurn() { play(sfx["turn"], key: "turn", minGap: 0.5, volume: 0.6) }

    // MARK: Music

    /// Plays (or keeps playing) the looping music of a character set.
    func playMusic(set: String) {
        wantedMusic = Synth.timbre(forSet: set)
        updateMusic()
    }

    func stopMusic() {
        wantedMusic = nil
        updateMusic()
    }

    private func updateMusic() {
        // Stay quiet while the player listens to their own music.
        let silenced = AVAudioSession.sharedInstance().secondaryAudioShouldBeSilencedHint
        let target = musicEnabled && !silenced ? wantedMusic : nil
        if target == playingMusic && (target == nil || musicPlayer.isPlaying) { return }
        guard let target else {
            playingMusic = nil
            fade(to: 0, over: 0.5) { [weak self] in self?.musicPlayer.stop() }
            return
        }
        guard musicCache[target] != nil else {
            render(target)
            return
        }
        let wasPlaying = playingMusic != nil && musicPlayer.isPlaying
        playingMusic = target
        fade(to: 0, over: wasPlaying ? 0.3 : 0) { [weak self] in
            guard let self, self.playingMusic == target else { return }
            if !self.started || !self.engine.isRunning { self.start() }
            guard self.started, self.engine.isRunning, let buffer = self.musicCache[target] else { return }
            self.musicPlayer.stop()
            self.musicPlayer.scheduleBuffer(buffer, at: nil, options: .loops, completionHandler: nil)
            self.musicPlayer.play()
            self.fade(to: 1, over: 1.2)
        }
    }

    private func render(_ timbre: Synth.Timbre) {
        guard !rendering.contains(timbre) else { return }
        rendering.insert(timbre)
        Task {
            let samples = await Self.renderMusic(timbre)
            rendering.remove(timbre)
            // Keep at most two loops in memory (about 4 MB each).
            if musicCache.count >= 2, let old = musicCache.keys.first(where: { $0 != wantedMusic }) { musicCache[old] = nil }
            musicCache[timbre] = buffer(samples)
            updateMusic()
        }
    }

    @concurrent nonisolated private static func renderMusic(_ timbre: Synth.Timbre) async -> [Float] {
        Synth.music(timbre)
    }

    /// Lowers the music under a jingle, then brings it back.
    private func duckMusic(_ seconds: Double) {
        guard enabled, playingMusic != nil else { return }
        duckToken += 1
        let token = duckToken
        Task {
            await rampDuck(to: 0.2, over: 0.12, token: token)
            try? await Task.sleep(for: .seconds(seconds))
            await rampDuck(to: 1, over: 0.8, token: token)
        }
    }

    private func rampDuck(to level: Float, over seconds: Double, token: Int) async {
        let from = duckLevel
        let steps = max(1, Int(seconds / 0.02))
        for i in 1...steps {
            try? await Task.sleep(for: .milliseconds(20))
            guard token == duckToken else { return }
            duckLevel = from + (level - from) * Float(i) / Float(steps)
            applyMusicVolume()
        }
    }

    /// Smooth fade (20 ms steps); a newer fade cancels an older one, whose `done` then never runs.
    private func fade(to level: Float, over seconds: Double, then done: (@MainActor () -> Void)? = nil) {
        fadeToken += 1
        let token = fadeToken
        let from = fadeLevel
        let steps = Int(seconds / 0.02)
        guard steps > 0 else { fadeLevel = level; applyMusicVolume(); done?(); return }
        Task {
            for i in 1...steps {
                try? await Task.sleep(for: .milliseconds(20))
                guard token == fadeToken else { return }
                fadeLevel = from + (level - from) * Float(i) / Float(steps)
                applyMusicVolume()
            }
            done?()
        }
    }

    private func applyMusicVolume() {
        musicPlayer.volume = musicVolume * fadeLevel * duckLevel
    }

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
