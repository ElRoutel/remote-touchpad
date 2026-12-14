import Foundation

/// Sits between the screen and the TouchpadEngine and keeps out touches that are
/// not meant for it, like the palm rejection of a Mac trackpad:
/// - a contact much bigger than a fingertip is a palm or the side of the hand,
/// - a touch that lands on the very edge waits until it moves, so the hand
///   holding the phone can rest there,
/// - touches too short to be taps are dropped by the engine (minTapDuration).
public final class TouchFilter {
    public struct Settings: Equatable, Sendable {
        public var enabled = true
        /// Contacts with a bigger radius, in points, are a palm
        public var palmRadius: Double = 35
        /// Width of the band along the edges where resting touches are ignored
        public var edgeMargin: Double = 12
        /// Distance a touch from the edge must move before it counts
        public var edgeMoveThreshold: Double = 15

        public init() {}
    }

    private enum State {
        case forwarded
        case waitingAtEdge(x: Double, y: Double)
        case rejected
    }

    public var settings = Settings()
    /// Size of the pad in points, to know where its edges are
    public var width: Double = 0
    public var height: Double = 0
    /// The biggest radius of the last finger that was let through, to set palmRadius
    public private(set) var lastFingerRadius: Double = 0

    private let engine: TouchpadEngine
    private var states: [Int: State] = [:]

    public init(engine: TouchpadEngine) {
        self.engine = engine
    }

    /// Forgets every touch and lets go of everything the engine holds.
    public func reset() {
        states.removeAll()
        engine.reset()
    }

    private func isPalm(_ sample: TouchSample) -> Bool {
        settings.enabled && sample.radius > settings.palmRadius
    }

    private func isAtEdge(_ sample: TouchSample) -> Bool {
        guard settings.enabled, width > 0, height > 0 else { return false }
        let margin = settings.edgeMargin
        return sample.x < margin || sample.y < margin ||
            sample.x > width - margin || sample.y > height - margin
    }

    private func noteRadius(_ sample: TouchSample, first: Bool) {
        lastFingerRadius = first ? sample.radius : max(lastFingerRadius, sample.radius)
    }

    public func began(_ touches: [TouchSample], time: TimeInterval) {
        var accepted: [TouchSample] = []
        for sample in touches {
            if isPalm(sample) {
                states[sample.id] = .rejected
            } else if isAtEdge(sample) {
                states[sample.id] = .waitingAtEdge(x: sample.x, y: sample.y)
            } else {
                states[sample.id] = .forwarded
                noteRadius(sample, first: true)
                accepted.append(sample)
            }
        }
        if !accepted.isEmpty {
            engine.began(accepted, time: time)
        }
    }

    public func moved(_ touches: [TouchSample], time: TimeInterval) {
        var moving: [TouchSample] = []
        var palms: [TouchSample] = []
        var starting: [TouchSample] = []
        for sample in touches {
            switch states[sample.id] {
            case .forwarded?:
                if isPalm(sample) {
                    // A finger that grew into a palm, e.g. the hand landing
                    states[sample.id] = .rejected
                    palms.append(sample)
                } else {
                    noteRadius(sample, first: false)
                    moving.append(sample)
                }
            case .waitingAtEdge(let x, let y)?:
                if isPalm(sample) {
                    states[sample.id] = .rejected
                } else if ((sample.x - x) * (sample.x - x) + (sample.y - y) * (sample.y - y)).squareRoot() >
                            settings.edgeMoveThreshold {
                    // It moves on purpose: it starts here
                    states[sample.id] = .forwarded
                    noteRadius(sample, first: true)
                    starting.append(sample)
                }
            case .rejected?, nil:
                break
            }
        }
        if !palms.isEmpty {
            engine.cancel(palms, time: time)
        }
        if !moving.isEmpty {
            engine.moved(moving, time: time)
        }
        if !starting.isEmpty {
            engine.began(starting, time: time)
        }
    }

    public func ended(_ touches: [TouchSample], time: TimeInterval) {
        var lifted: [TouchSample] = []
        for sample in touches {
            if case .forwarded? = states[sample.id] {
                lifted.append(sample)
            }
            states[sample.id] = nil
        }
        if !lifted.isEmpty {
            engine.ended(lifted, time: time)
        }
    }
}
