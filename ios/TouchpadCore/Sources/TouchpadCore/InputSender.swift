import Foundation

/// Collects pointer movement and scrolling and sends it at the server's update rate,
/// like InputController in inputcontroller.mjs. Fractions are kept for the next update.
public final class InputSender {
    public var updateRate: Int = 0
    private let scheduler: Scheduler
    private let send: (String) -> Void

    private var moveX = 0.0
    private var moveY = 0.0
    private var scrollH = 0.0
    private var scrollV = 0.0
    private var scrolling = false
    private var scrollFinish = false
    private var timerActive = false

    public init(scheduler: Scheduler, send: @escaping (String) -> Void) {
        self.scheduler = scheduler
        self.send = send
    }

    /// Forgets anything not yet sent, for a new connection.
    public func reset() {
        moveX = 0; moveY = 0; scrollH = 0; scrollV = 0
        scrolling = false; scrollFinish = false
    }

    private func update(fromTimer: Bool = false) {
        if timerActive && !fromTimer {
            return
        }
        timerActive = false
        var finished = true
        let x = Int(moveX.rounded(.towardZero))
        let y = Int(moveY.rounded(.towardZero))
        if x != 0 || y != 0 {
            send(Command.pointerMove(x, y))
            moveX -= Double(x)
            moveY -= Double(y)
            finished = false
        }
        let h = Int(scrollH.rounded(.towardZero))
        let v = Int(scrollV.rounded(.towardZero))
        if h != 0 || v != 0 {
            send(scrollFinish ? Command.scrollFinished(h, v) : Command.scrollInProgress(h, v))
            scrollH -= Double(h)
            scrollV -= Double(v)
            scrolling = !scrollFinish
            scrollFinish = false
            finished = false
        } else if scrollFinish && scrolling {
            send(Command.scrollFinishedEmpty)
            scrolling = false
            scrollFinish = false
        }
        timerActive = !finished && updateRate > 0
        if timerActive {
            scheduler.schedule(after: 1.0 / Double(updateRate)) { [weak self] in
                self?.update(fromTimer: true)
            }
        }
    }

    public func pointerMove(_ dx: Double, _ dy: Double) {
        guard dx.isFinite, dy.isFinite else { return }
        moveX += dx
        moveY += dy
        update()
    }

    public func pointerScroll(_ dh: Double, _ dv: Double, finish: Bool) {
        guard dh.isFinite, dv.isFinite else { return }
        scrollH += dh
        scrollV += dv
        scrollFinish = scrolling && scrollFinish || finish
        update()
    }

    public func pointerButton(_ button: PointerButton, pressed: Bool) {
        send(Command.pointerButton(button, pressed: pressed))
    }

    public func key(_ key: Key) {
        send(Command.key(key))
    }

    public func text(_ text: String) {
        send(Command.text(text))
    }
}
