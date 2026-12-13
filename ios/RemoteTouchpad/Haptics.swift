import CoreHaptics
import UIKit
import TouchpadCore

/// Plays vibrations with Core Haptics. Each kind has its own feel, so a right
/// click (two knocks) is told apart from a left click (one knock) by touch alone.
@MainActor
final class HapticPlayer {
    var settings = HapticSettings()

    private let supportsHaptics = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private var engine: CHHapticEngine?
    private var engineRunning = false
    private let fallback = UIImpactFeedbackGenerator(style: .heavy)

    init() {
        start()
    }

    /// Starts the engine, again after the app was in the background.
    func start() {
        guard supportsHaptics else {
            fallback.prepare()
            return
        }
        if engine == nil {
            guard let newEngine = try? CHHapticEngine() else { return }
            // Haptics only: lower latency, no audio session
            newEngine.playsHapticsOnly = true
            newEngine.isAutoShutdownEnabled = false
            newEngine.stoppedHandler = { [weak self] _ in
                Task { @MainActor in self?.engineRunning = false }
            }
            newEngine.resetHandler = { [weak self] in
                Task { @MainActor in
                    self?.engineRunning = false
                    self?.start()
                }
            }
            engine = newEngine
        }
        do {
            try engine?.start()
            engineRunning = true
        } catch {
            engineRunning = false
        }
    }

    func stop() {
        engine?.stop()
        engineRunning = false
    }

    /// How strong each kind is, relative to the intensity setting.
    private func scale(for kind: HapticKind) -> Double {
        switch kind {
        case .click, .rightClick, .middleClick, .hold: return 1
        case .gesture: return 0.9
        case .release: return 0.55
        case .button: return 0.7
        }
    }

    /// Plays a kind even when its switch is off, for the test buttons in settings.
    func play(_ kind: HapticKind, force: Bool = false) {
        guard force || settings.allows(kind) else { return }
        let intensity = Float(max(0, min(1, settings.intensity * scale(for: kind))))
        let sharpness = Float(max(0, min(1, settings.sharpness)))
        guard supportsHaptics, let engine else {
            fallback.impactOccurred(intensity: CGFloat(intensity))
            fallback.prepare()
            return
        }
        if !engineRunning {
            start()
        }
        do {
            let pattern = try CHHapticPattern(events: events(for: kind, intensity: intensity, sharpness: sharpness),
                                              parameters: [])
            let player = try engine.makePlayer(with: pattern)
            try player.start(atTime: CHHapticTimeImmediate)
        } catch {
            engineRunning = false
            fallback.impactOccurred(intensity: CGFloat(intensity))
        }
    }

    private func events(for kind: HapticKind, intensity: Float, sharpness: Float) -> [CHHapticEvent] {
        func knock(_ time: TimeInterval, _ level: Float = 1, sharp: Float? = nil) -> CHHapticEvent {
            CHHapticEvent(eventType: .hapticTransient, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * level),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharp ?? sharpness),
            ], relativeTime: time)
        }
        func rumble(_ time: TimeInterval, _ duration: TimeInterval, _ level: Float = 1) -> CHHapticEvent {
            CHHapticEvent(eventType: .hapticContinuous, parameters: [
                CHHapticEventParameter(parameterID: .hapticIntensity, value: intensity * level),
                CHHapticEventParameter(parameterID: .hapticSharpness, value: sharpness * 0.6),
            ], relativeTime: time, duration: duration)
        }
        let boost = settings.boost ? max(0.01, min(0.1, settings.boostDuration)) : 0
        var events: [CHHapticEvent]
        switch kind {
        case .click:
            events = [knock(0)]
            if boost > 0 { events.append(rumble(0, boost)) }
        case .rightClick:
            events = [knock(0), knock(0.07)]
            if boost > 0 { events += [rumble(0, boost), rumble(0.07, boost)] }
        case .middleClick:
            events = [knock(0), knock(0.06), knock(0.12)]
        case .hold:
            // A longer, rising buzz: the button is now held
            events = [knock(0), rumble(0, max(0.08, boost * 2), 0.8)]
        case .release:
            events = [knock(0, 1, sharp: min(1, sharpness + 0.3))]
        case .gesture:
            events = [knock(0), rumble(0.02, max(0.05, boost * 1.5), 0.7)]
        case .button:
            events = [knock(0, 1, sharp: min(1, sharpness + 0.2))]
        }
        return events
    }
}
