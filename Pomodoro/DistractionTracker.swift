enum FocusVerdict: Equatable {
    case focused
    case distracted
}

/// Turns individual screenshot verdicts into a focused or distracted state. One
/// distracted verdict can be a misread or a quick glance, so distraction needs
/// consecutive confirmations; a single focused verdict ends it so the timer
/// resumes as soon as the user is back.
struct DistractionTracker {
    enum Change: Equatable {
        case becameDistracted
        case becameFocused
    }

    static let confirmationsNeeded = 2

    private(set) var isDistracted = false
    private var consecutiveDistracted = 0

    /// A distracted verdict has been seen but not yet confirmed.
    var isAwaitingConfirmation: Bool {
        !isDistracted && consecutiveDistracted > 0
    }

    mutating func record(_ verdict: FocusVerdict) -> Change? {
        switch verdict {
        case .focused:
            consecutiveDistracted = 0

            guard isDistracted else {
                return nil
            }

            isDistracted = false
            return .becameFocused
        case .distracted:
            consecutiveDistracted += 1

            guard !isDistracted, consecutiveDistracted >= Self.confirmationsNeeded else {
                return nil
            }

            isDistracted = true
            return .becameDistracted
        }
    }

    mutating func reset() {
        isDistracted = false
        consecutiveDistracted = 0
    }
}
