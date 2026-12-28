// ScreenCaptureKit starts asynchronously. The menu, shortcut and quit path can
// all request a stop before startup completes. Issue one stop, then wait for
// the recording delegate to finish writing the file.
enum RecordingPhase {
    case starting, stopPending, running, stopping, finished

    /// Returns true only when the caller should now invoke stopCapture().
    mutating func requestStop() -> Bool {
        switch self {
        case .starting: self = .stopPending
        case .running: self = .stopping; return true
        case .stopPending, .stopping, .finished: break
        }
        return false
    }

    /// Deliver a queued stop as soon as startCapture() returns.
    mutating func didStart() -> Bool {
        switch self {
        case .starting: self = .running
        case .stopPending: self = .stopping; return true
        case .running, .stopping, .finished: break
        }
        return false
    }

    /// Stream and recording delegates can both report the same termination.
    mutating func finish() -> Bool {
        guard self != .finished else { return false }
        self = .finished
        return true
    }
}
