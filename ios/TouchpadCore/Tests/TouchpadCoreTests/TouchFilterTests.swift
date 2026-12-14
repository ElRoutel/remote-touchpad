import XCTest
@testable import TouchpadCore

private final class ButtonRecorder: TouchpadEngineDelegate {
    var buttons: [(PointerButton, Bool)] = []
    var moves = 0
    var scrolls = 0

    func touchpadMove(dx: Double, dy: Double) { moves += 1 }
    func touchpadScroll(dx: Double, dy: Double, finish: Bool) {
        if dx != 0 || dy != 0 { scrolls += 1 }
    }
    func touchpadButton(_ button: PointerButton, pressed: Bool) { buttons.append((button, pressed)) }
    func touchpadHaptic(_ kind: HapticKind) {}
    func touchpadGesture(_ gesture: PadGesture) {}

    var pressed: [PointerButton] { buttons.filter { $0.1 }.map { $0.0 } }
}

final class TouchFilterTests: XCTestCase {
    private var scheduler: ManualScheduler!
    private var engine: TouchpadEngine!
    private var filter: TouchFilter!
    private var recorder: ButtonRecorder!

    override func setUp() {
        scheduler = ManualScheduler(now: 100)
        engine = TouchpadEngine(scheduler: scheduler)
        recorder = ButtonRecorder()
        engine.delegate = recorder
        filter = TouchFilter(engine: engine)
        filter.width = 400
        filter.height = 800
    }

    private func t(_ id: Int, _ x: Double, _ y: Double, r: Double = 10) -> TouchSample {
        TouchSample(id: id, x: x, y: y, radius: r)
    }

    private func at(_ time: TimeInterval, _ body: (TimeInterval) -> Void) {
        scheduler.advance(to: time)
        body(time)
    }

    func testFingerTapGoesThrough() {
        at(100.00) { filter.began([t(1, 200, 400)], time: $0) }
        at(100.08) { filter.ended([t(1, 200, 400)], time: $0) }
        XCTAssertEqual(recorder.pressed, [.left])
        XCTAssertEqual(filter.lastFingerRadius, 10)
    }

    func testPalmIsIgnored() {
        at(100.00) { filter.began([t(1, 200, 400, r: 50)], time: $0) }
        at(100.08) { filter.ended([t(1, 200, 400, r: 50)], time: $0) }
        XCTAssertTrue(recorder.buttons.isEmpty)
    }

    func testPalmNextToAFingerDoesNotTurnAMoveIntoAScroll() {
        at(100.00) { filter.began([t(1, 200, 400), t(2, 300, 700, r: 45)], time: $0) }
        at(100.10) { filter.moved([t(1, 240, 400), t(2, 300, 700, r: 45)], time: $0) }
        XCTAssertEqual(recorder.moves, 1)
        XCTAssertEqual(recorder.scrolls, 0)
    }

    func testFingerThatGrowsIntoAPalmIsCancelled() {
        at(100.00) { filter.began([t(1, 200, 400)], time: $0) }
        at(100.04) { filter.moved([t(1, 201, 400, r: 60)], time: $0) }
        at(100.08) { filter.ended([t(1, 201, 400, r: 60)], time: $0) }
        scheduler.advance(to: 101)
        XCTAssertTrue(recorder.buttons.isEmpty)
        XCTAssertEqual(engine.touchCount, 0)
    }

    func testRestingTouchAtTheEdgeIsIgnored() {
        at(100.00) { filter.began([t(1, 3, 400)], time: $0) }
        at(100.08) { filter.ended([t(1, 3, 400)], time: $0) }
        XCTAssertTrue(recorder.buttons.isEmpty)
        // And it does not hold the button while resting
        at(101.00) { filter.began([t(2, 397, 400)], time: $0) }
        scheduler.advance(to: 102)
        XCTAssertTrue(recorder.buttons.isEmpty)
    }

    func testTouchFromTheEdgeCountsOnceItMoves() {
        at(100.00) { filter.began([t(1, 3, 400)], time: $0) }
        at(100.05) { filter.moved([t(1, 10, 400)], time: $0) }
        XCTAssertEqual(engine.touchCount, 0)
        at(100.10) { filter.moved([t(1, 40, 400)], time: $0) }
        XCTAssertEqual(engine.touchCount, 1)
        at(100.40) { filter.moved([t(1, 80, 400)], time: $0) }
        XCTAssertEqual(recorder.moves, 1)
    }

    func testOffLetsEverythingThrough() {
        filter.settings.enabled = false
        at(100.00) { filter.began([t(1, 3, 400, r: 60)], time: $0) }
        at(100.08) { filter.ended([t(1, 3, 400, r: 60)], time: $0) }
        XCTAssertEqual(recorder.pressed, [.left])
    }

    func testResetForgetsTouches() {
        at(100.00) { filter.began([t(1, 200, 400)], time: $0) }
        filter.reset()
        XCTAssertEqual(engine.touchCount, 0)
        at(100.08) { filter.ended([t(1, 200, 400)], time: $0) }
        XCTAssertTrue(recorder.buttons.isEmpty)
    }
}
