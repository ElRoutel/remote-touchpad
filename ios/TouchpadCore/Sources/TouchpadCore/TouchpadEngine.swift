import Foundation

/// One finger on the pad: its id and position in points.
public struct TouchSample: Equatable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double

    public init(id: Int, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

/// Moments the phone can vibrate for.
public enum HapticKind: String, CaseIterable, Sendable {
    /// One finger tap: left click, also the tap that ends a drag
    case click
    /// Two finger tap: right click
    case rightClick
    /// Three finger tap: middle click
    case middleClick
    /// A finger rested long enough and the left button is now held
    case hold
    /// A held button (from a hold or a drag) was let go
    case release
    /// Swipes and the four finger double tap
    case gesture
    /// On screen buttons
    case button
}

public enum PadGesture: String, Sendable {
    case fourFingerDoubleTap
    case threeFingerSwipeUp
    case threeFingerSwipeDown
    case fourFingerSwipeUp
    case fourFingerSwipeDown
}

public protocol TouchpadEngineDelegate: AnyObject {
    func touchpadMove(dx: Double, dy: Double)
    func touchpadScroll(dx: Double, dy: Double, finish: Bool)
    func touchpadButton(_ button: PointerButton, pressed: Bool)
    func touchpadHaptic(_ kind: HapticKind)
    func touchpadGesture(_ gesture: PadGesture)
}

/// The touchpad gestures of the web app (webdata/app/touchpad.mjs), ported to Swift.
/// Times are in seconds, positions in points (the same unit as CSS pixels on iOS).
public final class TouchpadEngine {
    public struct Settings: Equatable, Sendable {
        /// Distance a tap may move for 1...5 fingers before it counts as a move
        public var moveThreshold: [Double] = [10, 15, 15, 20, 20]
        /// Distance three or four fingers travel up or down for a swipe
        public var swipeThreshold: Double = 50
        /// Max time between two four finger taps for a double tap
        public var multiTapTimeout: TimeInterval = 0.4
        /// Max time a touch may last to be a tap
        public var touchTimeout: TimeInterval = 0.25
        /// Max time between a tap and the next touch to start dragging
        public var dragTimeout: TimeInterval = 0.35
        /// Time the button stays pressed after lifting while dragging, to move the finger
        public var dragLockTimeout: TimeInterval = 0.5
        /// Time one still finger rests before the left button is held
        public var holdTimeout: TimeInterval = 0.5
        /// Distance the finger may drift while resting for a hold
        public var holdMoveThreshold: Double = 10
        public var holdToClick: Bool = true
        /// [(points per second, multiplier)]
        public var acceleration: [(Double, Double)] = [(0, 0), (87, 1), (173, 1), (553, 2)]
        public var moveSpeed: Double = 1
        public var scrollSpeed: Double = 1

        public init() {}

        public static func == (lhs: Settings, rhs: Settings) -> Bool {
            lhs.moveThreshold == rhs.moveThreshold && lhs.swipeThreshold == rhs.swipeThreshold &&
                lhs.multiTapTimeout == rhs.multiTapTimeout && lhs.touchTimeout == rhs.touchTimeout &&
                lhs.dragTimeout == rhs.dragTimeout && lhs.dragLockTimeout == rhs.dragLockTimeout &&
                lhs.holdTimeout == rhs.holdTimeout && lhs.holdMoveThreshold == rhs.holdMoveThreshold &&
                lhs.holdToClick == rhs.holdToClick && lhs.moveSpeed == rhs.moveSpeed &&
                lhs.scrollSpeed == rhs.scrollSpeed &&
                lhs.acceleration.map { $0.0 } == rhs.acceleration.map { $0.0 } &&
                lhs.acceleration.map { $0.1 } == rhs.acceleration.map { $0.1 }
        }
    }

    private struct Touch {
        var id: Int
        var x: Double
        var y: Double
        var xStart: Double
        var yStart: Double
        var time: TimeInterval
    }

    public var settings = Settings()
    public weak var delegate: TouchpadEngineDelegate?
    private let scheduler: Scheduler

    private var moved = false
    private var startTime: TimeInterval = 0
    private var lastEndTime: TimeInterval = -.infinity
    private var releasedCount = 0
    private var ongoing: [Touch] = []
    private var dragging = false
    private var dragMoved = false
    private var heldByHold = false
    private var draggingTimer: Cancellable?
    private var holdTimer: Cancellable?
    private var swiped = false
    private var lastFourFingerTapTime: TimeInterval = -.infinity

    public init(scheduler: Scheduler) {
        self.scheduler = scheduler
    }

    public var touchCount: Int { ongoing.count }

    /// Lets go of everything, e.g. when the connection drops or the pad is hidden.
    public func reset() {
        holdTimer?.cancel()
        holdTimer = nil
        let buttonHeld = dragging || draggingTimer != nil
        draggingTimer?.cancel()
        draggingTimer = nil
        if buttonHeld {
            delegate?.touchpadButton(.left, pressed: false)
        }
        ongoing.removeAll()
        dragging = false
        dragMoved = false
        heldByHold = false
        releasedCount = 0
        moved = false
        swiped = false
    }

    func accelerationMultiplier(speed: Double) -> Double {
        let table = settings.acceleration
        for (i, (s2, a2)) in table.enumerated() {
            if s2 <= speed {
                continue
            }
            if i == 0 {
                return a2
            }
            let (s1, a1) = table[i - 1]
            return (speed - s1) / (s2 - s1) * (a2 - a1) + a1
        }
        return table.last?.1 ?? 1
    }

    private func index(of id: Int) -> Int? {
        ongoing.firstIndex { $0.id == id }
    }

    private func cancelHold() {
        holdTimer?.cancel()
        holdTimer = nil
    }

    private func handleDraggingTimeout() {
        draggingTimer = nil
        let wasDrag = dragMoved
        dragMoved = false
        delegate?.touchpadButton(.left, pressed: false)
        if wasDrag {
            delegate?.touchpadHaptic(.release)
        }
    }

    // One finger rested long enough: press the left button and keep it
    // pressed, moving the finger now drags like the tap-and-drag gesture
    private func handleHoldTimeout() {
        holdTimer = nil
        guard ongoing.count == 1, !dragging else { return }
        dragging = true
        dragMoved = false
        heldByHold = true
        delegate?.touchpadButton(.left, pressed: true)
        delegate?.touchpadHaptic(.hold)
    }

    public func began(_ touches: [TouchSample], time: TimeInterval) {
        guard !touches.isEmpty else { return }
        if ongoing.isEmpty {
            startTime = time
            moved = false
            swiped = false
        }
        for sample in touches {
            let touch = Touch(id: sample.id, x: sample.x, y: sample.y,
                              xStart: sample.x, yStart: sample.y, time: time)
            if let i = index(of: sample.id) {
                ongoing[i] = touch
            } else {
                ongoing.append(touch)
            }
        }
        lastEndTime = -.infinity
        if let timer = draggingTimer {
            timer.cancel()
            draggingTimer = nil
            dragging = true
        }
        // Only a single fresh finger can start a hold, a tap-and-drag
        // already holds the button
        cancelHold()
        if ongoing.count == 1 && !dragging && settings.holdToClick {
            holdTimer = scheduler.schedule(after: settings.holdTimeout) { [weak self] in
                self?.handleHoldTimeout()
            }
        }
        delegate?.touchpadScroll(dx: 0, dy: 0, finish: true)
    }

    public func ended(_ touches: [TouchSample], time: TimeInterval) {
        var found = false
        for sample in touches {
            guard let i = index(of: sample.id) else { continue }
            found = true
            ongoing.remove(at: i)
            releasedCount += 1
        }
        guard found else { return }
        cancelHold()
        lastEndTime = time
        delegate?.touchpadScroll(dx: 0, dy: 0, finish: true)
        if releasedCount > settings.moveThreshold.count {
            moved = true
        }
        guard ongoing.isEmpty && releasedCount >= 1 else { return }
        var endedDrag = false
        if dragging {
            dragging = false
            if dragMoved && moved {
                // Keep the button pressed, the drag continues if the pad
                // is touched again before the timeout
                draggingTimer = scheduler.schedule(after: settings.dragLockTimeout) { [weak self] in
                    self?.handleDraggingTimeout()
                }
            } else {
                // A tap ends the drag, a tap without dragging is a double click
                endedDrag = dragMoved
                let wasHold = heldByHold
                dragMoved = false
                heldByHold = false
                delegate?.touchpadButton(.left, pressed: false)
                if endedDrag && releasedCount == 1 && !moved {
                    // The tap that ends a drag is felt like a click
                    delegate?.touchpadHaptic(.click)
                } else if wasHold || endedDrag {
                    delegate?.touchpadHaptic(.release)
                }
            }
        }
        if !endedDrag && !moved && releasedCount == 4 {
            if time - lastFourFingerTapTime < settings.multiTapTimeout {
                lastFourFingerTapTime = -.infinity
                delegate?.touchpadHaptic(.gesture)
                delegate?.touchpadGesture(.fourFingerDoubleTap)
            } else {
                lastFourFingerTapTime = time
            }
        } else if !endedDrag && !moved && releasedCount <= 3 &&
                    time - startTime < settings.touchTimeout {
            let button: PointerButton
            let haptic: HapticKind
            switch releasedCount {
            case 2:
                button = .right
                haptic = .rightClick
            case 3:
                button = .middle
                haptic = .middleClick
            default:
                button = .left
                haptic = .click
            }
            delegate?.touchpadButton(button, pressed: true)
            delegate?.touchpadHaptic(haptic)
            if button == .left {
                draggingTimer = scheduler.schedule(after: settings.dragTimeout) { [weak self] in
                    self?.handleDraggingTimeout()
                }
            } else {
                delegate?.touchpadButton(button, pressed: false)
            }
        }
        releasedCount = 0
    }

    public func moved(_ touches: [TouchSample], time: TimeInterval) {
        var sumX = 0.0
        var sumY = 0.0
        var found = false
        for sample in touches {
            guard let i = index(of: sample.id) else { continue }
            found = true
            let touch = ongoing[i]
            let fromStartX = sample.x - touch.xStart
            let fromStartY = sample.y - touch.yStart
            let fromStart = (fromStartX * fromStartX + fromStartY * fromStartY).squareRoot()
            if holdTimer != nil && fromStart > settings.holdMoveThreshold {
                cancelHold()
            }
            if !moved {
                let count = ongoing.count
                if count > settings.moveThreshold.count ||
                    fromStart > settings.moveThreshold[count - 1] ||
                    time - startTime >= settings.touchTimeout {
                    moved = true
                }
            }
            let dx = sample.x - touch.x
            let dy = sample.y - touch.y
            let timeDelta = time - touch.time
            let speedX = timeDelta > 0 ? abs(dx) / timeDelta : .infinity
            let speedY = timeDelta > 0 ? abs(dy) / timeDelta : .infinity
            if dx != 0 { sumX += dx * accelerationMultiplier(speed: speedX) }
            if dy != 0 { sumY += dy * accelerationMultiplier(speed: speedY) }
            ongoing[i].x = sample.x
            ongoing[i].y = sample.y
            ongoing[i].time = time
        }
        guard found else { return }
        if moved && time - lastEndTime >= settings.touchTimeout {
            if ongoing.count == 1 || dragging {
                dragMoved = dragMoved || dragging
                delegate?.touchpadMove(dx: sumX * settings.moveSpeed, dy: sumY * settings.moveSpeed)
            } else if ongoing.count == 2 {
                delegate?.touchpadScroll(dx: -sumX * settings.scrollSpeed,
                                         dy: -sumY * settings.scrollSpeed, finish: false)
            }
        }
        detectSwipe()
    }

    // Three or four fingers moving up or down together, once per gesture
    private func detectSwipe() {
        let count = ongoing.count
        guard !swiped, !dragging, count == 3 || count == 4 else { return }
        var dx = 0.0
        var dy = 0.0
        for touch in ongoing {
            dx += touch.x - touch.xStart
            dy += touch.y - touch.yStart
        }
        dx /= Double(count)
        dy /= Double(count)
        guard abs(dy) >= settings.swipeThreshold, abs(dy) >= abs(dx) else { return }
        swiped = true
        delegate?.touchpadHaptic(.gesture)
        let gesture: PadGesture
        if count == 3 {
            gesture = dy < 0 ? .threeFingerSwipeUp : .threeFingerSwipeDown
        } else {
            gesture = dy < 0 ? .fourFingerSwipeUp : .fourFingerSwipeDown
        }
        delegate?.touchpadGesture(gesture)
    }
}
