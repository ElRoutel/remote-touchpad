import Foundation

/// One finger on the pad: its id and position in points.
public struct TouchSample: Equatable, Sendable {
    public var id: Int
    public var x: Double
    public var y: Double
    /// Radius of the contact in points (UITouch.majorRadius), 0 when unknown
    public var radius: Double

    public init(id: Int, x: Double, y: Double, radius: Double = 0) {
        self.id = id
        self.x = x
        self.y = y
        self.radius = radius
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
    /// Fingers moving left: the next workspace comes in from the right, like spaces on a Mac
    case threeFingerSwipeLeft
    case threeFingerSwipeRight
    case fourFingerSwipeLeft
    case fourFingerSwipeRight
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
        /// Distance three or four fingers travel up, down or sideways for a swipe
        public var swipeThreshold: Double = 50
        /// Max time between two four finger taps for a double tap
        public var multiTapTimeout: TimeInterval = 0.4
        /// Max time a touch may last to be a tap
        public var touchTimeout: TimeInterval = 0.25
        /// Touches shorter than this are glitches or brushes, not taps
        public var minTapDuration: TimeInterval = 0.02
        /// Max time between a tap and the next touch to start dragging
        public var dragTimeout: TimeInterval = 0.35
        /// Time the button stays pressed after lifting while dragging, to move the finger
        public var dragLockTimeout: TimeInterval = 0.5
        /// Time one still finger rests before the left button is held
        public var holdTimeout: TimeInterval = 0.5
        /// Distance the finger may drift while resting for a hold
        public var holdMoveThreshold: Double = 10
        public var holdToClick: Bool = true
        /// How much the pointer speeds up with the finger's speed, like macOS:
        /// 0 is linear, 1 is the default curve, 2 is strong
        public var pointerAcceleration: Double = 1
        /// The same for two finger scrolling, which starts at 1:1 so content follows the fingers
        public var scrollAcceleration: Double = 1
        /// Scrolling keeps going and slows down after the fingers lift
        public var inertia: Bool = true
        /// Share of the scroll speed kept per millisecond, 0.998 is UIScrollView's normal rate
        public var inertiaFriction: Double = 0.998
        /// Finger speed in points per second needed at lift to start the inertia
        public var inertiaMinSpeed: Double = 150
        /// Finger speed in points per second at which the inertia stops
        public var inertiaStopSpeed: Double = 25
        public var moveSpeed: Double = 1
        public var scrollSpeed: Double = 1

        public init() {}
    }

    /// Finger speed in points per second at which the curve is halfway
    static let accelerationHalfSpeed = 600.0
    static let accelerationPower = 1.5
    /// Time constant of the finger speed smoothing, touch samples are noisy
    static let speedSmoothing: TimeInterval = 0.025
    /// Recent scroll output looked at to measure the speed at lift
    static let inertiaWindow: TimeInterval = 0.08
    /// The fingers must have been scrolling this recently for the inertia to start
    static let inertiaMaxPause: TimeInterval = 0.05
    static let inertiaFrame: TimeInterval = 1.0 / 60.0

    private struct Touch {
        var id: Int
        var x: Double
        var y: Double
        var xStart: Double
        var yStart: Double
        var time: TimeInterval
        /// Smoothed speed of the finger in points per second
        var speed: Double = 0
    }

    private struct ScrollSample {
        var time: TimeInterval
        /// What was sent, in the server's units
        var dx: Double
        var dy: Double
        /// What the fingers did, in points (sum of the fingers)
        var rawX: Double
        var rawY: Double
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
    private var scrollSamples: [ScrollSample] = []
    private var inertiaTimer: Cancellable?
    private var inertiaVX = 0.0
    private var inertiaVY = 0.0
    private var inertiaStop = 0.0

    public init(scheduler: Scheduler) {
        self.scheduler = scheduler
    }

    public var touchCount: Int { ongoing.count }

    /// Lets go of everything, e.g. when the connection drops or the pad is hidden.
    public func reset() {
        stopInertia(finish: false)
        scrollSamples.removeAll()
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

    /// 0 at rest, 0.5 at the half speed, close to 1 for fast flicks
    static func accelerationShare(speed: Double) -> Double {
        guard speed.isFinite else { return 1 }
        guard speed > 0 else { return 0 }
        let ratio = pow(speed / accelerationHalfSpeed, accelerationPower)
        return ratio / (1 + ratio)
    }

    /// Pointer gain for a finger speed: slow movements are slower than the finger,
    /// for precision, fast ones cover more of the screen. A smooth curve, like macOS.
    func pointerGain(speed: Double) -> Double {
        let amount = max(0, settings.pointerAcceleration)
        let low = max(0.25, 1 - 0.5 * amount)
        let high = 1 + 3 * amount
        return low + (high - low) * Self.accelerationShare(speed: speed)
    }

    /// Scroll gain: 1:1 when slow, so the page follows the fingers, more when flicking
    func scrollGain(speed: Double) -> Double {
        let amount = max(0, settings.scrollAcceleration)
        return 1 + 2 * amount * Self.accelerationShare(speed: speed)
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
        // Touching the pad stops the scroll inertia, like on a Mac
        stopInertia(finish: false)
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
        // The scroll keeps going on its own when the fingers lift while moving,
        // it finishes when the inertia stops
        if !startInertia(time: time) && inertiaTimer == nil {
            delegate?.touchpadScroll(dx: 0, dy: 0, finish: true)
        }
        scrollSamples.removeAll()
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
                    time - startTime < settings.touchTimeout &&
                    time - startTime >= settings.minTapDuration {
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
        var scrollX = 0.0
        var scrollY = 0.0
        var rawX = 0.0
        var rawY = 0.0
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
            // The speed of the whole movement, not of each axis, so diagonal
            // lines keep their direction
            var speed = touch.speed
            if timeDelta > 0 {
                let instant = (dx * dx + dy * dy).squareRoot() / timeDelta
                let weight = 1 - exp(-timeDelta / Self.speedSmoothing)
                speed += (instant - speed) * weight
            }
            let pointer = pointerGain(speed: speed)
            let scroll = scrollGain(speed: speed)
            sumX += dx * pointer
            sumY += dy * pointer
            scrollX += dx * scroll
            scrollY += dy * scroll
            rawX += dx
            rawY += dy
            ongoing[i].x = sample.x
            ongoing[i].y = sample.y
            ongoing[i].time = time
            ongoing[i].speed = speed
        }
        guard found else { return }
        if moved && time - lastEndTime >= settings.touchTimeout {
            if ongoing.count == 1 || dragging {
                dragMoved = dragMoved || dragging
                stopInertia(finish: true)
                delegate?.touchpadMove(dx: sumX * settings.moveSpeed, dy: sumY * settings.moveSpeed)
            } else if ongoing.count == 2 {
                let outX = -scrollX * settings.scrollSpeed
                let outY = -scrollY * settings.scrollSpeed
                delegate?.touchpadScroll(dx: outX, dy: outY, finish: false)
                scrollSamples.append(ScrollSample(time: time, dx: outX, dy: outY, rawX: rawX, rawY: rawY))
                scrollSamples.removeAll { $0.time < time - Self.inertiaWindow }
            }
        }
        detectSwipe()
    }

    // Three or four fingers moving up, down or sideways together, once per gesture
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
        let gesture: PadGesture
        if abs(dy) >= settings.swipeThreshold && abs(dy) >= abs(dx) {
            if count == 3 {
                gesture = dy < 0 ? .threeFingerSwipeUp : .threeFingerSwipeDown
            } else {
                gesture = dy < 0 ? .fourFingerSwipeUp : .fourFingerSwipeDown
            }
        } else if abs(dx) >= settings.swipeThreshold && abs(dx) > abs(dy) {
            if count == 3 {
                gesture = dx < 0 ? .threeFingerSwipeLeft : .threeFingerSwipeRight
            } else {
                gesture = dx < 0 ? .fourFingerSwipeLeft : .fourFingerSwipeRight
            }
        } else {
            return
        }
        swiped = true
        delegate?.touchpadHaptic(.gesture)
        delegate?.touchpadGesture(gesture)
    }

    // MARK: Scroll inertia

    public var isCoasting: Bool { inertiaTimer != nil }

    /// Starts the inertia if two fingers were scrolling fast when they lifted.
    private func startInertia(time: TimeInterval) -> Bool {
        guard settings.inertia, inertiaTimer == nil, ongoing.count <= 1,
              let last = scrollSamples.last, time - last.time <= Self.inertiaMaxPause
        else { return false }
        let recent = scrollSamples.filter { $0.time >= time - Self.inertiaWindow }
        guard let first = recent.first else { return false }
        // Each sample holds the movement since the one before, so the first
        // one covers one gap between samples before its time
        let gap = recent.count > 1 ? (last.time - first.time) / Double(recent.count - 1) : Self.inertiaFrame
        let span = max(time - first.time + gap, 0.001)
        let vx = recent.reduce(0) { $0 + $1.dx } / span
        let vy = recent.reduce(0) { $0 + $1.dy } / span
        // Speed of one finger, the samples hold the sum of two
        let rawX = recent.reduce(0) { $0 + $1.rawX } / span / 2
        let rawY = recent.reduce(0) { $0 + $1.rawY } / span / 2
        let rawSpeed = (rawX * rawX + rawY * rawY).squareRoot()
        let speed = (vx * vx + vy * vy).squareRoot()
        guard rawSpeed >= settings.inertiaMinSpeed, speed > 0 else { return false }
        inertiaVX = vx
        inertiaVY = vy
        inertiaStop = speed / rawSpeed * settings.inertiaStopSpeed
        scheduleInertiaFrame()
        return true
    }

    private func scheduleInertiaFrame() {
        inertiaTimer = scheduler.schedule(after: Self.inertiaFrame) { [weak self] in
            self?.inertiaFrameElapsed()
        }
    }

    private func inertiaFrameElapsed() {
        guard inertiaTimer != nil else { return }
        let decay = pow(settings.inertiaFriction, Self.inertiaFrame * 1000)
        inertiaVX *= decay
        inertiaVY *= decay
        let speed = (inertiaVX * inertiaVX + inertiaVY * inertiaVY).squareRoot()
        if speed < inertiaStop {
            inertiaTimer = nil
            delegate?.touchpadScroll(dx: 0, dy: 0, finish: true)
            return
        }
        delegate?.touchpadScroll(dx: inertiaVX * Self.inertiaFrame, dy: inertiaVY * Self.inertiaFrame,
                                 finish: false)
        scheduleInertiaFrame()
    }

    private func stopInertia(finish: Bool) {
        guard let timer = inertiaTimer else { return }
        timer.cancel()
        inertiaTimer = nil
        inertiaVX = 0
        inertiaVY = 0
        if finish {
            delegate?.touchpadScroll(dx: 0, dy: 0, finish: true)
        }
    }

    // MARK: Rejected touches

    /// Forgets touches that turned out to be a palm or a resting finger.
    /// They never count as a tap; a drag keeps its button like after a lift.
    public func cancel(_ touches: [TouchSample], time: TimeInterval) {
        guard touches.contains(where: { index(of: $0.id) != nil }) else { return }
        moved = true
        ended(touches, time: time)
    }
}
