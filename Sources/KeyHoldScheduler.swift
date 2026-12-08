// Copyright (c) 2026 Skylance. All rights reserved.
import Foundation

final class KeyHoldScheduler {
    private enum Slot: Hashable {
        case longPress, repeatPress, safetyTimeout
    }

    private let queue: DispatchQueue
    private let lock = NSRecursiveLock()
    private var generation: UInt64 = 0
    private var active: [Slot: UInt64] = [:]
    private var pending: [Slot: DispatchWorkItem] = [:]
    private var repeatTimer: DispatchSourceTimer?

    init(queue: DispatchQueue = .main) {
        self.queue = queue
    }

    deinit { cancelAll() }

    func scheduleLongPress(after delay: TimeInterval, handler: @escaping () -> Void) {
        schedule(.longPress, after: delay, handler: handler)
    }

    func scheduleSafetyTimeout(after delay: TimeInterval, handler: @escaping () -> Void) {
        schedule(.safetyTimeout, after: delay, handler: handler)
    }

    func scheduleRepeat(initialDelay: TimeInterval, interval: TimeInterval, handler: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        repeatTimer?.cancel()
        let token = nextToken(for: .repeatPress)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.delay(initialDelay),
                       repeating: Self.delay(interval, minimum: 0.001), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            self?.fire(.repeatPress, token: token, handler: handler)
        }
        repeatTimer = timer
        timer.activate()
    }

    func cancelAll() {
        lock.lock()
        defer { lock.unlock() }
        generation += 1
        active.removeAll()
        for work in pending.values { work.cancel() }
        pending.removeAll()
        repeatTimer?.cancel()
        repeatTimer = nil
    }

    private func schedule(_ slot: Slot, after delay: TimeInterval, handler: @escaping () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        pending[slot]?.cancel()
        let token = nextToken(for: slot)
        let work = DispatchWorkItem { [weak self] in
            self?.fire(slot, token: token, handler: handler)
        }
        pending[slot] = work
        queue.asyncAfter(deadline: .now() + Self.delay(delay), execute: work)
    }

    private func nextToken(for slot: Slot) -> UInt64 {
        generation += 1
        active[slot] = generation
        return generation
    }

    private func fire(_ slot: Slot, token: UInt64, handler: () -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard active[slot] == token else { return }
        if slot != .repeatPress {
            active[slot] = nil
            pending[slot] = nil
        }
        // A callback may cancel or replace work on this scheduler.
        handler()
    }

    private static func delay(_ value: TimeInterval, minimum: TimeInterval = 0) -> TimeInterval {
        value.isNaN ? minimum : max(minimum, value)
    }
}
