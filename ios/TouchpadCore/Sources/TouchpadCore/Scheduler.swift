import Foundation

public protocol Cancellable: AnyObject {
    func cancel()
}

/// Runs code later. The app uses the main queue, tests use ManualScheduler.
public protocol Scheduler: AnyObject {
    @discardableResult
    func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) -> Cancellable
}

public final class DispatchScheduler: Scheduler {
    private let queue: DispatchQueue

    public init(queue: DispatchQueue = .main) {
        self.queue = queue
    }

    private final class Item: Cancellable {
        let work: DispatchWorkItem
        init(_ work: DispatchWorkItem) { self.work = work }
        func cancel() { work.cancel() }
    }

    @discardableResult
    public func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) -> Cancellable {
        let work = DispatchWorkItem(block: action)
        queue.asyncAfter(deadline: .now() + delay, execute: work)
        return Item(work)
    }
}

/// A clock that only moves when told to, for tests.
public final class ManualScheduler: Scheduler {
    private final class Task: Cancellable {
        let time: TimeInterval
        let order: Int
        let action: () -> Void
        var cancelled = false
        init(time: TimeInterval, order: Int, action: @escaping () -> Void) {
            self.time = time
            self.order = order
            self.action = action
        }
        func cancel() { cancelled = true }
    }

    public private(set) var now: TimeInterval
    private var tasks: [Task] = []
    private var counter = 0

    public init(now: TimeInterval = 0) {
        self.now = now
    }

    public var pendingCount: Int { tasks.filter { !$0.cancelled }.count }

    @discardableResult
    public func schedule(after delay: TimeInterval, _ action: @escaping () -> Void) -> Cancellable {
        counter += 1
        let task = Task(time: now + delay, order: counter, action: action)
        tasks.append(task)
        return task
    }

    /// Moves the clock to a time, running what is due on the way.
    public func advance(to time: TimeInterval) {
        while true {
            tasks.removeAll { $0.cancelled }
            guard let next = tasks.filter({ $0.time <= time })
                .min(by: { ($0.time, $0.order) < ($1.time, $1.order) }) else { break }
            tasks.removeAll { $0 === next }
            now = max(now, next.time)
            next.action()
        }
        now = max(now, time)
    }

    public func advance(by delta: TimeInterval) {
        advance(to: now + delta)
    }
}
