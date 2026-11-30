import Foundation

enum MovieStage: String, Sendable {
    case preparing = "Preparing movie"
    case decoding = "Decoding media"
    case cadence = "Checking frame rate"
    case filtering = "Filtering video"
    case replaying = "Writing clear frames"
    case encoding = "Finishing video"
    case audio = "Saving audio and video"
    case complete = "Finished"
}

struct MovieProgressState: Sendable {
    var stage = MovieStage.preparing
    var fraction: Double?
    var position = 0.0
    var duration: Double?
    var inspected = 0, dropped = 0
    var replayed = 0, replayTotal = 0
    var filterStarted: TimeInterval?
    var scanSecondsRemaining: Double? {
        guard stage == .filtering, let start = filterStarted, let fraction,
              fraction > 0.01, fraction < 1 else { return nil }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        return elapsed >= 2 ? elapsed * (1 - fraction) / fraction : nil
    }
}

/// One tracker belongs to one movie pass. The UI samples a snapshot at 4 Hz,
/// independent of frame rate, without enqueuing main-thread work per frame.
final class MovieProgress: @unchecked Sendable {
    private let lock = NSLock()
    private var state = MovieProgressState()
    var snapshot: MovieProgressState { lock.withLock { state } }

    func timeline(_ stage: MovieStage, at seconds: Double, duration: Double?,
                  inspected: Int = 0, dropped: Int = 0) {
        lock.withLock {
            state.stage = stage
            state.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            state.position = max(0, min(seconds.isFinite ? seconds : 0, state.duration ?? .infinity))
            state.fraction = state.duration.map { state.position / $0 }
            if stage == .filtering {
                if state.filterStarted == nil { state.filterStarted = ProcessInfo.processInfo.systemUptime }
                state.inspected = inspected
                state.dropped = dropped
            }
        }
    }

    func replay(_ finished: Int, total: Int) {
        lock.withLock {
            state.stage = .replaying
            state.replayed = finished
            state.replayTotal = total
            state.fraction = Double(finished) / Double(total)
        }
    }

    func stage(_ stage: MovieStage, fraction: Double? = nil) {
        lock.withLock {
            state.stage = stage
            state.fraction = fraction.map { max(0, min(1, $0)) }
        }
    }
}
