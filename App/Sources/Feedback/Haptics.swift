import CoreHaptics
import UIKit

/// Core Haptics wrapper. Intensity and sharpness grow with the chain step.
final class Haptics {
    static let shared = Haptics()

    var enabled = true
    private var engine: CHHapticEngine?
    private var lastFire: TimeInterval = 0
    private let supports = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private let light = UIImpactFeedbackGenerator(style: .light)
    private let selection = UISelectionFeedbackGenerator()
    private let notify = UINotificationFeedbackGenerator()

    private init() {}

    func prepare() {
        guard supports, engine == nil else { return }
        engine = try? CHHapticEngine()
        engine?.isAutoShutdownEnabled = true
        try? engine?.start()
        light.prepare()
    }

    private func play(_ events: [CHHapticEvent]) {
        guard enabled else { return }
        guard supports else { light.impactOccurred(); return }
        if engine == nil { prepare() }
        guard let engine else { return }
        do {
            let pattern = try CHHapticPattern(events: events, parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            // Engine may have stopped (background, audio interruption): restart once.
            try? engine.start()
            if let pattern = try? CHHapticPattern(events: events, parameters: []),
               let player = try? engine.makePlayer(with: pattern) {
                try? player.start(atTime: CHHapticTimeImmediate)
            }
        }
    }

    private func tap(_ intensity: Double, _ sharpness: Double, at time: TimeInterval = 0) -> CHHapticEvent {
        CHHapticEvent(eventType: .hapticTransient, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(intensity)),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(sharpness)),
        ], relativeTime: time)
    }

    private func throttled(_ gap: TimeInterval = 0.05) -> Bool {
        let now = ProcessInfo.processInfo.systemUptime
        if now - lastFire < gap { return true }
        lastFire = now
        return false
    }

    /// n = chain step (1 = plain merge).
    func merge(chain n: Int) {
        guard !throttled() else { return }
        let i = min(0.45 + 0.1 * Double(n - 1), 1.0)
        let s = min(0.35 + 0.08 * Double(n - 1), 0.9)
        var ev = [tap(i, s)]
        if n >= 4 { ev.append(tap(i * 0.7, s, at: 0.06)) }
        play(ev)
    }

    func land(_ strength: Double) {
        guard strength > 0.25, !throttled(0.08) else { return }
        play([tap(0.25 + 0.4 * strength, 0.2)])
    }

    func capture() {
        guard !throttled() else { return }
        play([tap(0.7, 0.8), tap(0.5, 0.9, at: 0.07)])
    }

    func skill() { play([tap(0.8, 0.5), tap(0.6, 0.3, at: 0.08), tap(0.4, 0.2, at: 0.16)]) }

    func hero() {
        var ev: [CHHapticEvent] = []
        for k in 0..<6 { ev.append(tap(0.4 + 0.1 * Double(k), 0.4, at: Double(k) * 0.07)) }
        ev.append(CHHapticEvent(eventType: .hapticContinuous, parameters: [
            CHHapticEventParameter(parameterID: .hapticIntensity, value: 0.9),
            CHHapticEventParameter(parameterID: .hapticSharpness, value: 0.3),
        ], relativeTime: 0.45, duration: 0.35))
        play(ev)
    }

    /// Danger heartbeat; `urgency` 0...1 speeds it up (caller schedules the beats).
    func heartbeat() { play([tap(0.25, 0.1), tap(0.15, 0.1, at: 0.12)]) }

    func select() {
        guard enabled else { return }
        selection.selectionChanged()
    }

    func success() {
        guard enabled else { return }
        notify.notificationOccurred(.success)
    }

    func warning() {
        guard enabled else { return }
        notify.notificationOccurred(.warning)
    }
}
