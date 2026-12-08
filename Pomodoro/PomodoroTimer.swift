import Foundation

enum PomodoroPhase: Equatable {
    case idle
    case focus
    case shortBreak
    case longBreak
}

struct TimerDurations: Codable, Equatable {
    static let focusSessionsPerLongBreak = 4

    var focusMinutes = 25
    var shortBreakMinutes = 5
    var longBreakMinutes = 15

    func length(of phase: PomodoroPhase) -> TimeInterval {
        switch phase {
        case .idle:
            return 0
        case .focus:
            return TimeInterval(focusMinutes) * 60
        case .shortBreak:
            return TimeInterval(shortBreakMinutes) * 60
        case .longBreak:
            return TimeInterval(longBreakMinutes) * 60
        }
    }
}

/// Deadline-based Pomodoro clock. Time runs down only while it isn't paused, so
/// pausing during a distraction keeps that time out of the focus session.
struct PomodoroTimer {
    private(set) var phase = PomodoroPhase.idle
    private(set) var completedFocusSessions = 0
    private var deadline: Date?
    private var pausedRemaining: TimeInterval?

    var isPaused: Bool {
        pausedRemaining != nil
    }

    /// Position of the current or next focus session within its cycle, starting at 1.
    var sessionInCycle: Int {
        completedFocusSessions % TimerDurations.focusSessionsPerLongBreak + 1
    }

    func remaining(at now: Date) -> TimeInterval {
        if let pausedRemaining {
            return pausedRemaining
        }

        guard let deadline else {
            return 0
        }

        return max(0, deadline.timeIntervalSince(now))
    }

    func isFinished(at now: Date) -> Bool {
        phase != .idle && !isPaused && remaining(at: now) <= 0
    }

    mutating func start(_ phase: PomodoroPhase, durations: TimerDurations, at now: Date) {
        self.phase = phase
        pausedRemaining = nil
        deadline = phase == .idle ? nil : now.addingTimeInterval(durations.length(of: phase))
    }

    mutating func pause(at now: Date) {
        guard phase != .idle, !isPaused else {
            return
        }

        pausedRemaining = remaining(at: now)
        deadline = nil
    }

    mutating func resume(at now: Date) {
        guard let pausedRemaining else {
            return
        }

        deadline = now.addingTimeInterval(pausedRemaining)
        self.pausedRemaining = nil
    }

    mutating func stop() {
        phase = .idle
        deadline = nil
        pausedRemaining = nil
    }

    /// Ends the current phase: a completed focus session starts a break (a long one
    /// after every fourth session), and a finished break returns to idle.
    mutating func finishPhase(durations: TimerDurations, at now: Date) {
        switch phase {
        case .focus:
            completedFocusSessions += 1
            let isLongBreak = completedFocusSessions % TimerDurations.focusSessionsPerLongBreak == 0
            start(isLongBreak ? .longBreak : .shortBreak, durations: durations, at: now)
        case .shortBreak, .longBreak, .idle:
            stop()
        }
    }
}
