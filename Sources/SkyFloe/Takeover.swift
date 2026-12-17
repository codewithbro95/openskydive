import AppKit
import Observation

/// Use actual travel and reversals, not event counts, so the gesture also
/// works with high polling-rate mice. A straight sweep is never a shake.
struct PointerGesture {
    enum Result { case ignore, takeOver }
    private var turn: CGPoint
    private var extreme: CGPoint
    private var lastPoint: CGPoint
    private var lastTime: TimeInterval
    private var started: TimeInterval
    private var extremeTime: TimeInterval
    private var axis: CGPoint?
    private var reversals = 0

    init(at point: CGPoint, time: TimeInterval) {
        turn = point
        extreme = point
        lastPoint = point
        lastTime = time
        started = time
        extremeTime = time
    }

    mutating func move(to point: CGPoint, time: TimeInterval) -> Result {
        if time - lastTime > 0.15 || time < lastTime {
            self = Self(at: point, time: time)
            return .ignore
        }
        if time - started > 0.45 { self = Self(at: lastPoint, time: lastTime) }
        lastPoint = point
        lastTime = time
        let dx = point.x - turn.x, dy = point.y - turn.y
        if let axis {
            let projection = (point.x - extreme.x) * axis.x + (point.y - extreme.y) * axis.y
            if projection > 0 {
                extreme = point
                extremeTime = time
            } else if projection <= -45 {
                let elapsed = time - extremeTime
                let sideways = abs((point.x - extreme.x) * axis.y - (point.y - extreme.y) * axis.x)
                guard elapsed > 0, -projection / elapsed >= 650,
                      sideways <= max(24, -projection * 0.6) else {
                    self = Self(at: point, time: time)
                    return .ignore
                }
                reversals += 1
                if reversals >= 2 { return .takeOver }
                self.axis = CGPoint(x: -axis.x, y: -axis.y)
                turn = extreme
                extreme = point
                extremeTime = time
            }
        } else {
            let length = hypot(dx, dy)
            if length >= 45 {
                guard time > started, length / (time - started) >= 650 else {
                    self = Self(at: point, time: time)
                    return .ignore
                }
                axis = CGPoint(x: dx / length, y: dy / length)
                extreme = point
                extremeTime = time
            }
        }
        return .ignore
    }
}

/// A single task owns desktop input. Holding here also holds a completed
/// model response until the user decides whether the task should continue.
@MainActor
@Observable
final class Takeover {
    private(set) var pending = false
    @ObservationIgnored private var gesture: PointerGesture?
    @ObservationIgnored private var waiter: CheckedContinuation<Void, Never>?

    func begin(at point: CGPoint, time: TimeInterval) {
        gesture = PointerGesture(at: point, time: time)
    }

    func move(to point: CGPoint, time: TimeInterval) -> PointerGesture.Result {
        gesture?.move(to: point, time: time) ?? .ignore
    }

    func pause() { pending = true }

    func resume(at point: CGPoint, time: TimeInterval) {
        gesture = PointerGesture(at: point, time: time)
        release()
    }

    func end() {
        gesture = nil
        release()
    }

    private func release() {
        pending = false
        let waiting = waiter
        waiter = nil
        waiting?.resume()
    }

    func checkpoint() async throws {
        try Task.checkCancellation()
        while pending {
            await withCheckedContinuation { waiter = $0 }
            try Task.checkCancellation()
        }
    }

    static func answer(_ text: String) -> Bool? {
        switch SpokenIntent.clean(text) {
        case "no", "no thanks", "no thank you", "no keep going", "no, keep going", "keep going",
             "carry on", "go ahead", "continue", "resume", "no continue", "no, continue", "you continue":
            false
        case "yes", "yes please", "yes, please", "take over", "i'll take over", "let me take over",
             "yes take over", "yes, take over", "yes i will", "i do":
            true
        default: nil
        }
    }
}
