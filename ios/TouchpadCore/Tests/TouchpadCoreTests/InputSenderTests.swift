import XCTest
@testable import TouchpadCore

final class InputSenderTests: XCTestCase {
    func testMovesAreBatchedAtUpdateRate() {
        let scheduler = ManualScheduler()
        var sent: [String] = []
        let sender = InputSender(scheduler: scheduler) { sent.append($0) }
        sender.updateRate = 10
        sender.pointerMove(1.6, 0)
        XCTAssertEqual(sent, ["m1;0"])
        sender.pointerMove(2.6, -1.2)
        sender.pointerMove(0.5, 0)
        XCTAssertEqual(sent, ["m1;0"], "waits for the next update")
        scheduler.advance(by: 0.1)
        // 0.6 left over + 3.1 = 3.7 -> 3, -1.2 -> -1
        XCTAssertEqual(sent, ["m1;0", "m3;-1"])
    }

    func testFractionsAreKept() {
        let scheduler = ManualScheduler()
        var sent: [String] = []
        let sender = InputSender(scheduler: scheduler) { sent.append($0) }
        sender.pointerMove(0.4, 0)
        sender.pointerMove(0.4, 0)
        XCTAssertEqual(sent, [])
        sender.pointerMove(0.4, 0)
        XCTAssertEqual(sent, ["m1;0"])
    }

    func testScrollFinishes() {
        let scheduler = ManualScheduler()
        var sent: [String] = []
        let sender = InputSender(scheduler: scheduler) { sent.append($0) }
        sender.pointerScroll(0, 0, finish: true)
        XCTAssertEqual(sent, [])
        sender.pointerScroll(0, -3, finish: false)
        XCTAssertEqual(sent, ["s0;-3"])
        sender.pointerScroll(0, 0, finish: true)
        XCTAssertEqual(sent, ["s0;-3", "S"])
    }

    func testButtonsAndKeysGoAtOnce() {
        let scheduler = ManualScheduler()
        var sent: [String] = []
        let sender = InputSender(scheduler: scheduler) { sent.append($0) }
        sender.updateRate = 30
        sender.pointerMove(5, 5)
        sender.pointerButton(.left, pressed: true)
        sender.key(.volumeUp)
        sender.text("a")
        XCTAssertEqual(sent, ["m5;5", "b0;1", "k2", "ta"])
    }
}
