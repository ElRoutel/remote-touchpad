import SwiftUI
import UIKit
import TouchpadCore

/// The surface that reads the fingers. UIKit gives every finger, with
/// sub-point precision and, on ProMotion screens, up to 120 samples a second.
final class TouchpadUIView: UIView {
    weak var engine: TouchpadEngine?
    var preciseTouches = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    private func sample(_ touch: UITouch, at point: CGPoint) -> TouchSample {
        TouchSample(id: ObjectIdentifier(touch).hashValue, x: Double(point.x), y: Double(point.y))
    }

    private func location(_ touch: UITouch) -> CGPoint {
        preciseTouches ? touch.preciseLocation(in: self) : touch.location(in: self)
    }

    private func time(_ touches: Set<UITouch>) -> TimeInterval {
        touches.map(\.timestamp).max() ?? ProcessInfo.processInfo.systemUptime
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        engine?.began(touches.map { sample($0, at: location($0)) }, time: time(touches))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let engine else { return }
        guard preciseTouches, let event else {
            engine.moved(touches.map { sample($0, at: location($0)) }, time: time(touches))
            return
        }
        // Every sample since the last frame, in time order; fingers sampled
        // at the same moment are passed together
        var samples: [(time: TimeInterval, sample: TouchSample)] = []
        for touch in touches {
            let coalesced = event.coalescedTouches(for: touch) ?? [touch]
            for item in coalesced {
                samples.append((item.timestamp, sample(touch, at: item.preciseLocation(in: self))))
            }
        }
        samples.sort { $0.time < $1.time }
        var index = 0
        while index < samples.count {
            let moment = samples[index].time
            var group: [TouchSample] = []
            while index < samples.count && samples[index].time == moment {
                group.append(samples[index].sample)
                index += 1
            }
            engine.moved(group, time: moment)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        engine?.ended(touches.map { sample($0, at: location($0)) }, time: time(touches))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        engine?.ended(touches.map { sample($0, at: location($0)) }, time: time(touches))
    }
}

struct TouchpadSurface: UIViewRepresentable {
    let engine: TouchpadEngine
    let preciseTouches: Bool

    func makeUIView(context: Context) -> TouchpadUIView {
        let view = TouchpadUIView()
        view.engine = engine
        view.preciseTouches = preciseTouches
        return view
    }

    func updateUIView(_ view: TouchpadUIView, context: Context) {
        view.engine = engine
        view.preciseTouches = preciseTouches
    }
}
