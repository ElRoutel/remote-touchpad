import SwiftUI
import UIKit
import TouchpadCore

/// The surface that reads the fingers. UIKit gives every finger, with
/// sub-point precision and, on ProMotion screens, up to 120 samples a second.
final class TouchpadUIView: UIView {
    weak var filter: TouchFilter?
    var preciseTouches = true

    override init(frame: CGRect) {
        super.init(frame: frame)
        isMultipleTouchEnabled = true
        backgroundColor = .clear
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        filter?.width = Double(bounds.width)
        filter?.height = Double(bounds.height)
    }

    /// The id comes from the touch that lasts the whole gesture, the position
    /// and size from the sample (a coalesced one may be passed as `item`).
    private func sample(_ touch: UITouch, at point: CGPoint, item: UITouch? = nil) -> TouchSample {
        TouchSample(id: ObjectIdentifier(touch).hashValue, x: Double(point.x), y: Double(point.y),
                    radius: Double((item ?? touch).majorRadius))
    }

    private func location(_ touch: UITouch) -> CGPoint {
        preciseTouches ? touch.preciseLocation(in: self) : touch.location(in: self)
    }

    private func time(_ touches: Set<UITouch>) -> TimeInterval {
        touches.map(\.timestamp).max() ?? ProcessInfo.processInfo.systemUptime
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        filter?.began(touches.map { sample($0, at: location($0)) }, time: time(touches))
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let filter else { return }
        guard preciseTouches, let event else {
            filter.moved(touches.map { sample($0, at: location($0)) }, time: time(touches))
            return
        }
        // Every sample since the last frame, in time order; fingers sampled
        // at the same moment are passed together
        var samples: [(time: TimeInterval, sample: TouchSample)] = []
        for touch in touches {
            let coalesced = event.coalescedTouches(for: touch) ?? [touch]
            for item in coalesced {
                samples.append((item.timestamp, sample(touch, at: item.preciseLocation(in: self), item: item)))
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
            filter.moved(group, time: moment)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        filter?.ended(touches.map { sample($0, at: location($0)) }, time: time(touches))
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        filter?.ended(touches.map { sample($0, at: location($0)) }, time: time(touches))
    }
}

struct TouchpadSurface: UIViewRepresentable {
    let filter: TouchFilter
    let preciseTouches: Bool

    func makeUIView(context: Context) -> TouchpadUIView {
        let view = TouchpadUIView()
        view.filter = filter
        view.preciseTouches = preciseTouches
        return view
    }

    func updateUIView(_ view: TouchpadUIView, context: Context) {
        view.filter = filter
        view.preciseTouches = preciseTouches
        view.setNeedsLayout()
    }
}
