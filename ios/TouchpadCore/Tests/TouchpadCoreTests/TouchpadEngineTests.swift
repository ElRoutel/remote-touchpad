import XCTest
@testable import TouchpadCore

private final class Recorder: TouchpadEngineDelegate {
    enum Event: Equatable {
        case move(Double, Double)
        case scroll(Double, Double, Bool)
        case button(PointerButton, Bool)
        case haptic(HapticKind)
        case gesture(PadGesture)
    }

    var events: [Event] = []
    /// Scroll finished calls without movement, not kept in events
    var emptyFinishes = 0

    func touchpadMove(dx: Double, dy: Double) { events.append(.move(dx, dy)) }
    func touchpadScroll(dx: Double, dy: Double, finish: Bool) {
        // Empty finish calls happen on every touch, they only matter to the sender
        if dx == 0 && dy == 0 && finish {
            emptyFinishes += 1
            return
        }
        events.append(.scroll(dx, dy, finish))
    }
    func touchpadButton(_ button: PointerButton, pressed: Bool) { events.append(.button(button, pressed)) }
    func touchpadHaptic(_ kind: HapticKind) { events.append(.haptic(kind)) }
    func touchpadGesture(_ gesture: PadGesture) { events.append(.gesture(gesture)) }

    var buttons: [Event] { events.filter { if case .button = $0 { return true } else { return false } } }
    var haptics: [HapticKind] {
        events.compactMap { if case .haptic(let kind) = $0 { return kind } else { return nil } }
    }
    var moves: [Event] { events.filter { if case .move = $0 { return true } else { return false } } }
}

final class TouchpadEngineTests: XCTestCase {
    private var scheduler: ManualScheduler!
    private var engine: TouchpadEngine!
    private var recorder: Recorder!

    override func setUp() {
        scheduler = ManualScheduler(now: 100)
        engine = TouchpadEngine(scheduler: scheduler)
        recorder = Recorder()
        engine.delegate = recorder
    }

    private func t(_ id: Int, _ x: Double, _ y: Double) -> TouchSample {
        TouchSample(id: id, x: x, y: y)
    }

    /// Moves the clock and feeds an event at that time.
    private func at(_ time: TimeInterval, _ body: (TimeInterval) -> Void) {
        scheduler.advance(to: time)
        body(time)
    }

    func testOneFingerTapClicksAndVibrates() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.10) { engine.ended([t(1, 50, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [.button(.left, true)])
        XCTAssertEqual(recorder.haptics, [.click])
        scheduler.advance(to: 101)
        XCTAssertEqual(recorder.buttons, [.button(.left, true), .button(.left, false)])
        XCTAssertEqual(recorder.haptics, [.click], "a plain tap has no release vibration")
    }

    func testTwoAndThreeFingerTaps() {
        at(100.00) { engine.began([t(1, 50, 50), t(2, 90, 50)], time: $0) }
        at(100.10) { engine.ended([t(1, 50, 50), t(2, 90, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [.button(.right, true), .button(.right, false)])
        at(102.00) { engine.began([t(3, 50, 50), t(4, 90, 50), t(5, 130, 50)], time: $0) }
        at(102.10) { engine.ended([t(3, 50, 50), t(4, 90, 50), t(5, 130, 50)], time: $0) }
        XCTAssertEqual(recorder.haptics, [.rightClick, .middleClick])
        XCTAssertEqual(recorder.buttons.suffix(2), [.button(.middle, true), .button(.middle, false)])
    }

    func testSlowTouchIsNotATap() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.30) { engine.ended([t(1, 50, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [])
    }

    func testPointerMovesLinearlyWithoutAcceleration() {
        engine.settings.pointerAcceleration = 0
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.10) { engine.moved([t(1, 70, 50)], time: $0) }
        guard case .move(let dx, let dy) = recorder.moves.first else {
            return XCTFail("no move")
        }
        XCTAssertEqual(dx, 20, accuracy: 0.0001)
        XCTAssertEqual(dy, 0)
        at(100.20) { engine.ended([t(1, 70, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [], "moving is not a click")
    }

    /// Moves one finger 300 points in steps at a speed and returns how far the pointer went.
    private func pointerDistance(pointsPerSecond: Double) -> Double {
        let step = 1.0 / 120.0
        let stepDistance = pointsPerSecond * step
        let steps = Int((300 / stepDistance).rounded())
        let start = scheduler.now + 1
        at(start) { engine.began([t(9, 0, 100)], time: $0) }
        recorder.events.removeAll()
        for i in 1...steps {
            at(start + Double(i) * step) { engine.moved([t(9, Double(i) * stepDistance, 100)], time: $0) }
        }
        at(start + Double(steps + 1) * step) { engine.ended([t(9, Double(steps) * stepDistance, 100)], time: $0) }
        return recorder.moves.reduce(0.0) { sum, event in
            if case .move(let dx, _) = event { return sum + dx }
            return sum
        }
    }

    func testSlowMovementIsPreciseAndFastCoversMore() {
        let slow = pointerDistance(pointsPerSecond: 60)
        let medium = pointerDistance(pointsPerSecond: 400)
        let fast = pointerDistance(pointsPerSecond: 2000)
        XCTAssertLessThan(slow, 300, "slow movements move less than the finger")
        XCTAssertGreaterThan(fast, 600, "fast flicks move a lot more than the finger")
        XCTAssertLessThan(slow, medium)
        XCTAssertLessThan(medium, fast)
    }

    func testGainCurveIsSmoothAndBounded() {
        XCTAssertEqual(engine.pointerGain(speed: 0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(engine.pointerGain(speed: TouchpadEngine.accelerationHalfSpeed), 2.25, accuracy: 0.0001)
        XCTAssertEqual(engine.pointerGain(speed: .infinity), 4, accuracy: 0.0001)
        var previous = 0.0
        for speed in stride(from: 0.0, through: 5000, by: 50) {
            let gain = engine.pointerGain(speed: speed)
            XCTAssertGreaterThanOrEqual(gain, previous)
            previous = gain
        }
        XCTAssertEqual(engine.scrollGain(speed: 0), 1, accuracy: 0.0001, "slow scrolling follows the fingers")
    }

    func testDiagonalKeepsItsDirection() {
        at(100.00) { engine.began([t(1, 0, 0)], time: $0) }
        at(100.01) { engine.moved([t(1, 12, 6)], time: $0) }
        at(100.02) { engine.moved([t(1, 30, 15)], time: $0) }
        XCTAssertEqual(recorder.moves.count, 2)
        for case .move(let dx, let dy) in recorder.moves {
            XCTAssertEqual(dx, 2 * dy, accuracy: 0.0001)
        }
    }

    func testTwoFingersScroll() {
        at(100.00) { engine.began([t(1, 50, 50), t(2, 90, 50)], time: $0) }
        at(100.10) { engine.moved([t(1, 50, 80), t(2, 90, 80)], time: $0) }
        let scrolls = recorder.events.filter { if case .scroll = $0 { return true } else { return false } }
        XCTAssertEqual(scrolls.count, 1)
        if case .scroll(let dx, let dy, let finish) = scrolls[0] {
            XCTAssertEqual(dx, 0)
            XCTAssertLessThan(dy, 0, "content follows the fingers like the web app")
            XCTAssertFalse(finish)
        }
    }

    func testHoldPressesAndReleases() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        scheduler.advance(to: 100.6)
        XCTAssertEqual(recorder.buttons, [.button(.left, true)])
        XCTAssertEqual(recorder.haptics, [.hold])
        at(101.00) { engine.ended([t(1, 50, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [.button(.left, true), .button(.left, false)])
        XCTAssertEqual(recorder.haptics, [.hold, .release])
    }

    func testHoldThenDragKeepsButtonUntilLockTimeout() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        scheduler.advance(to: 100.6)
        at(100.70) { engine.moved([t(1, 80, 60)], time: $0) }
        at(100.80) { engine.moved([t(1, 120, 70)], time: $0) }
        XCTAssertFalse(recorder.moves.isEmpty)
        at(100.90) { engine.ended([t(1, 120, 70)], time: $0) }
        XCTAssertEqual(recorder.buttons, [.button(.left, true)], "drag lock keeps it pressed")
        scheduler.advance(to: 101.5)
        XCTAssertEqual(recorder.buttons, [.button(.left, true), .button(.left, false)])
        XCTAssertEqual(recorder.haptics, [.hold, .release])
    }

    func testDriftCancelsHold() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.20) { engine.moved([t(1, 70, 50)], time: $0) }
        scheduler.advance(to: 101)
        XCTAssertEqual(recorder.buttons, [])
    }

    func testHoldCanBeTurnedOff() {
        engine.settings.holdToClick = false
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        scheduler.advance(to: 101)
        XCTAssertEqual(recorder.buttons, [])
    }

    func testTapAndDragThenTapToEnd() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.10) { engine.ended([t(1, 50, 50)], time: $0) }
        // Touch again before the drag timeout: drag
        at(100.20) { engine.began([t(2, 50, 50)], time: $0) }
        at(100.50) { engine.moved([t(2, 90, 50)], time: $0) }
        at(100.60) { engine.ended([t(2, 90, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [.button(.left, true)])
        // Tap during the drag lock ends the drag and feels like a click
        at(100.80) { engine.began([t(3, 90, 50)], time: $0) }
        at(100.85) { engine.ended([t(3, 90, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [.button(.left, true), .button(.left, false)])
        XCTAssertEqual(recorder.haptics, [.click, .click])
    }

    func testDoubleTapIsDoubleClick() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.08) { engine.ended([t(1, 50, 50)], time: $0) }
        at(100.15) { engine.began([t(2, 50, 50)], time: $0) }
        at(100.22) { engine.ended([t(2, 50, 50)], time: $0) }
        scheduler.advance(to: 101)
        XCTAssertEqual(recorder.buttons, [
            .button(.left, true), .button(.left, false), .button(.left, true), .button(.left, false),
        ])
        XCTAssertEqual(recorder.haptics, [.click, .click])
    }

    func testFourFingerDoubleTap() {
        let four = [t(1, 10, 50), t(2, 40, 50), t(3, 70, 50), t(4, 100, 50)]
        at(100.00) { engine.began(four, time: $0) }
        at(100.10) { engine.ended(four, time: $0) }
        at(100.20) { engine.began(four, time: $0) }
        at(100.30) { engine.ended(four, time: $0) }
        XCTAssertEqual(recorder.events.last, .gesture(.fourFingerDoubleTap))
        XCTAssertEqual(recorder.haptics, [.gesture])
    }

    func testThreeFingerSwipeUpOnce() {
        at(100.00) { engine.began([t(1, 10, 300), t(2, 40, 300), t(3, 70, 300)], time: $0) }
        at(100.10) { engine.moved([t(1, 10, 260), t(2, 40, 260), t(3, 70, 260)], time: $0) }
        at(100.20) { engine.moved([t(1, 10, 200), t(2, 40, 200), t(3, 70, 200)], time: $0) }
        at(100.30) { engine.moved([t(1, 10, 100), t(2, 40, 100), t(3, 70, 100)], time: $0) }
        let gestures = recorder.events.filter { if case .gesture = $0 { return true } else { return false } }
        XCTAssertEqual(gestures, [.gesture(.threeFingerSwipeUp)])
    }

    func testFourFingerSwipeDown() {
        let start = [t(1, 10, 100), t(2, 40, 100), t(3, 70, 100), t(4, 100, 100)]
        let end = start.map { t($0.id, $0.x, $0.y + 80) }
        at(100.00) { engine.began(start, time: $0) }
        at(100.20) { engine.moved(end, time: $0) }
        XCTAssertEqual(recorder.events.last, .gesture(.fourFingerSwipeDown))
    }

    func testResetLetsGoOfHeldButton() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        scheduler.advance(to: 100.6)
        engine.reset()
        XCTAssertEqual(recorder.buttons, [.button(.left, true), .button(.left, false)])
        XCTAssertEqual(scheduler.pendingCount, 0)
    }

    func testHorizontalSwipesForWorkspaces() {
        let three = [t(1, 300, 100), t(2, 300, 130), t(3, 300, 160)]
        at(100.00) { engine.began(three, time: $0) }
        at(100.10) { engine.moved(three.map { t($0.id, $0.x - 30, $0.y + 5) }, time: $0) }
        at(100.20) { engine.moved(three.map { t($0.id, $0.x - 80, $0.y + 10) }, time: $0) }
        at(100.30) { engine.moved(three.map { t($0.id, $0.x - 150, $0.y + 10) }, time: $0) }
        at(100.40) { engine.ended(three.map { t($0.id, $0.x - 150, $0.y + 10) }, time: $0) }
        let four = [t(5, 100, 100), t(6, 100, 130), t(7, 100, 160), t(8, 100, 190)]
        at(101.00) { engine.began(four, time: $0) }
        at(101.20) { engine.moved(four.map { t($0.id, $0.x + 90, $0.y) }, time: $0) }
        let gestures = recorder.events.filter { if case .gesture = $0 { return true } else { return false } }
        XCTAssertEqual(gestures, [.gesture(.threeFingerSwipeLeft), .gesture(.fourFingerSwipeRight)])
        XCTAssertEqual(recorder.buttons, [], "a swipe is not a click")
    }

    /// Scrolls two fingers down at a speed and lifts them while moving.
    private func flick(pointsPerSecond: Double, liftAfterPause: TimeInterval = 0) {
        let step = 1.0 / 120.0
        let stepDistance = pointsPerSecond * step
        at(100.00) { engine.began([t(1, 50, 50), t(2, 90, 50)], time: $0) }
        var y = 50.0
        var time = 100.0
        for _ in 0..<40 {
            y += stepDistance
            time += step
            at(time) { engine.moved([t(1, 50, y), t(2, 90, y)], time: $0) }
        }
        at(time + step + liftAfterPause) { engine.ended([t(1, 50, y), t(2, 90, y)], time: $0) }
    }

    private var scrolls: [(Double, Double, Bool)] {
        recorder.events.compactMap {
            if case .scroll(let dx, let dy, let finish) = $0 { return (dx, dy, finish) }
            return nil
        }
    }

    func testScrollKeepsGoingAndSlowsDownAfterAFlick() {
        flick(pointsPerSecond: 1200)
        let duringFingers = scrolls.count
        XCTAssertTrue(engine.isCoasting)
        scheduler.advance(by: 0.5)
        let coast = scrolls.dropFirst(duringFingers).map { $0.1 }
        XCTAssertGreaterThan(coast.count, 10)
        XCTAssertTrue(coast.allSatisfy { $0 < 0 }, "same direction as the fingers")
        XCTAssertGreaterThan(abs(coast.first!), abs(coast.last!), "it slows down")
        XCTAssertFalse(scrolls.dropFirst(duringFingers).contains { $0.2 }, "not finished while coasting")
        let finishes = recorder.emptyFinishes
        scheduler.advance(by: 10)
        XCTAssertFalse(engine.isCoasting)
        XCTAssertEqual(recorder.emptyFinishes, finishes + 1, "finished when it stops")
        XCTAssertEqual(scheduler.pendingCount, 0)
    }

    func testTouchStopsTheInertia() {
        flick(pointsPerSecond: 1200)
        scheduler.advance(by: 0.1)
        at(scheduler.now) { engine.began([t(3, 50, 50)], time: $0) }
        XCTAssertFalse(engine.isCoasting)
        let count = scrolls.count
        scheduler.advance(by: 1)
        XCTAssertEqual(scrolls.count, count)
    }

    func testNoInertiaAfterSlowScrollOrPause() {
        flick(pointsPerSecond: 80)
        XCTAssertFalse(engine.isCoasting)
        engine.reset()
        flick(pointsPerSecond: 1200, liftAfterPause: 0.2)
        XCTAssertFalse(engine.isCoasting, "the fingers stopped before lifting")
    }

    func testInertiaCanBeTurnedOff() {
        engine.settings.inertia = false
        flick(pointsPerSecond: 1200)
        XCTAssertFalse(engine.isCoasting)
    }

    func testVeryShortTouchIsNotATap() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.01) { engine.ended([t(1, 50, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [])
    }

    func testCancelledTouchIsNeverATap() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        at(100.05) { engine.cancel([t(1, 50, 50)], time: $0) }
        scheduler.advance(to: 101)
        XCTAssertEqual(recorder.buttons, [])
        XCTAssertEqual(engine.touchCount, 0)
    }
}
