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

    func touchpadMove(dx: Double, dy: Double) { events.append(.move(dx, dy)) }
    func touchpadScroll(dx: Double, dy: Double, finish: Bool) {
        // Empty finish calls happen on every touch, they only matter to the sender
        if dx == 0 && dy == 0 && finish { return }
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

    func testOneFingerMovesPointerWithAcceleration() {
        at(100.00) { engine.began([t(1, 50, 50)], time: $0) }
        // 20 points in 0.1 s = 200 pt/s, past the 173 point: multiplier 1 + (27/380)
        at(100.10) { engine.moved([t(1, 70, 50)], time: $0) }
        guard case .move(let dx, let dy) = recorder.moves.first else {
            return XCTFail("no move")
        }
        XCTAssertEqual(dx, 20 * (1 + 27.0 / 380.0), accuracy: 0.0001)
        XCTAssertEqual(dy, 0)
        at(100.20) { engine.ended([t(1, 70, 50)], time: $0) }
        XCTAssertEqual(recorder.buttons, [], "moving is not a click")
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

    func testAccelerationTable() {
        XCTAssertEqual(engine.accelerationMultiplier(speed: 0), 0)
        XCTAssertEqual(engine.accelerationMultiplier(speed: 43.5), 0.5, accuracy: 0.0001)
        XCTAssertEqual(engine.accelerationMultiplier(speed: 100), 1)
        XCTAssertEqual(engine.accelerationMultiplier(speed: 553), 2)
        XCTAssertEqual(engine.accelerationMultiplier(speed: .infinity), 2)
    }
}
