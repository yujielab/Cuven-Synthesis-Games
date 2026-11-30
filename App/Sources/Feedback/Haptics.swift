import CoreHaptics
import MergeCore
import UIKit

/// Core Haptics wrapper. Intensity and sharpness grow with the chain step.
final class Haptics {
    static let shared = Haptics()

    var enabled = true
    private var engine: CHHapticEngine?
    private var lastFire: TimeInterval = 0
    /// Landings have their own clock, so a bump never swallows the merge or capture right after it.
    private var lastLand: TimeInterval = 0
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

    /// Builds Core Haptics events from the shared, unit-tested patterns.
    private func events(_ taps: [HapticTap]) -> [CHHapticEvent] {
        taps.map { t in
            let params = [CHHapticEventParameter(parameterID: .hapticIntensity, value: Float(t.intensity)),
                          CHHapticEventParameter(parameterID: .hapticSharpness, value: Float(t.sharpness))]
            return t.duration > 0
                ? CHHapticEvent(eventType: .hapticContinuous, parameters: params, relativeTime: t.time, duration: t.duration)
                : CHHapticEvent(eventType: .hapticTransient, parameters: params, relativeTime: t.time)
        }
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
        play(events(HapticCurve.merge(chain: n)))
    }

    func land(_ strength: Double) {
        guard let taps = HapticCurve.land(strength: strength) else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLand >= 0.08, now - lastFire >= 0.05 else { return }
        lastLand = now
        play(events(taps))
    }

    func capture() {
        guard !throttled() else { return }
        play(events(HapticCurve.capture))
    }

    func skill() { play(events(HapticCurve.skill)) }

    func hero() { play(events(HapticCurve.hero)) }

    /// Danger heartbeat (the caller schedules beats with HapticCurve.heartbeatInterval).
    func heartbeat() { play(events(HapticCurve.heartbeat)) }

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
