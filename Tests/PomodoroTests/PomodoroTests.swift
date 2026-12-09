import XCTest
@testable import Pomodoro

final class PomodoroTimerTests: XCTestCase {
    private let durations = TimerDurations(focusMinutes: 25, shortBreakMinutes: 5, longBreakMinutes: 15)
    private let start = Date(timeIntervalSince1970: 1_000)

    func testPausingStopsTheCountdown() {
        var timer = PomodoroTimer()
        timer.start(.focus, durations: durations, at: start)
        timer.pause(at: start.addingTimeInterval(60))

        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(600)), 24 * 60)

        timer.resume(at: start.addingTimeInterval(600))
        XCTAssertEqual(timer.remaining(at: start.addingTimeInterval(660)), 23 * 60)
    }

    func testPausedTimerNeverFinishes() {
        var timer = PomodoroTimer()
        timer.start(.focus, durations: durations, at: start)
        timer.pause(at: start)

        XCTAssertFalse(timer.isFinished(at: start.addingTimeInterval(3_600)))
    }

    func testEveryFourthFocusSessionEarnsALongBreak() {
        var timer = PomodoroTimer()
        var breaks: [PomodoroPhase] = []

        for _ in 0..<4 {
            timer.start(.focus, durations: durations, at: start)
            timer.finishPhase(durations: durations, at: start)
            breaks.append(timer.phase)
            timer.finishPhase(durations: durations, at: start)
        }

        XCTAssertEqual(breaks, [.shortBreak, .shortBreak, .shortBreak, .longBreak])
        XCTAssertEqual(timer.phase, .idle)
    }

    func testStoppingDoesNotCountTheSession() {
        var timer = PomodoroTimer()
        timer.start(.focus, durations: durations, at: start)
        timer.stop()

        XCTAssertEqual(timer.completedFocusSessions, 0)
        XCTAssertEqual(timer.sessionInCycle, 1)
    }
}

final class DistractionTrackerTests: XCTestCase {
    func testDistractionNeedsConsecutiveConfirmations() {
        var tracker = DistractionTracker()

        XCTAssertNil(tracker.record(.distracted))
        XCTAssertTrue(tracker.isAwaitingConfirmation)
        XCTAssertEqual(tracker.record(.distracted), .becameDistracted)
    }

    func testFocusedVerdictInBetweenResetsConfirmation() {
        var tracker = DistractionTracker()

        XCTAssertNil(tracker.record(.distracted))
        XCTAssertNil(tracker.record(.focused))
        XCTAssertNil(tracker.record(.distracted))
        XCTAssertFalse(tracker.isDistracted)
    }

    func testOneFocusedVerdictEndsDistraction() {
        var tracker = DistractionTracker()
        _ = tracker.record(.distracted)
        _ = tracker.record(.distracted)

        XCTAssertEqual(tracker.record(.focused), .becameFocused)
        XCTAssertFalse(tracker.isDistracted)
    }
}

final class ScreenFingerprintTests: XCTestCase {
    func testSmallChangesInTheSameWindowMatch() {
        let original = ScreenFingerprint(windowKey: "editor", luminance: Array(repeating: 100, count: 256))
        var typed = original.luminance
        typed[10] = 160

        XCTAssertTrue(original.closelyMatches(ScreenFingerprint(windowKey: "editor", luminance: typed)))
    }

    func testDifferentWindowsOrLargeChangesDoNotMatch() {
        let original = ScreenFingerprint(windowKey: "editor", luminance: Array(repeating: 100, count: 256))

        XCTAssertFalse(original.closelyMatches(ScreenFingerprint(windowKey: "browser", luminance: original.luminance)))
        XCTAssertFalse(original.closelyMatches(ScreenFingerprint(windowKey: "editor", luminance: Array(repeating: 140, count: 256))))
    }
}

final class ScreenJudgeRuleTests: XCTestCase {
    func testOnlyUnrelatedDistractingContentIsADistraction() {
        XCTAssertEqual(ScreenJudge.verdict(category: "social media", relatedToGoal: "no"), .distracted)
        XCTAssertEqual(ScreenJudge.verdict(category: "entertainment", relatedToGoal: "unclear"), .distracted)
        XCTAssertEqual(ScreenJudge.verdict(category: "entertainment", relatedToGoal: "yes"), .focused)
        XCTAssertEqual(ScreenJudge.verdict(category: "work tool", relatedToGoal: "no"), .focused)
        XCTAssertEqual(ScreenJudge.verdict(category: "learning material", relatedToGoal: "no"), .focused)
    }

    func testGoalCanOnlyExcuseDistractingContentWhenOneIsSet() {
        XCTAssertTrue(ScreenJudge.needsGoalCheck(category: "shopping", goal: "Buy a standing desk"))
        XCTAssertFalse(ScreenJudge.needsGoalCheck(category: "shopping", goal: " \n"))
        XCTAssertFalse(ScreenJudge.needsGoalCheck(category: "work tool", goal: "Buy a standing desk"))
    }

    func testSiteNameComesFromTheEndOrStartOfTheTitle() {
        XCTAssertEqual(ScreenJudge.siteName(inTitle: "(3) Elon Musk on X: \"Starship is go for launch\" / X"), "X")
        XCTAssertEqual(ScreenJudge.siteName(inTitle: "Rick Astley - Never Gonna Give You Up (Official Video) - YouTube"), "YouTube")
        XCTAssertEqual(ScreenJudge.siteName(inTitle: "BBC News - Breaking news, video and the latest top stories"), "BBC News")
        XCTAssertEqual(ScreenJudge.siteName(inTitle: "What is the scariest thing you've seen : r/AskReddit"), "r/AskReddit")
        XCTAssertNil(ScreenJudge.siteName(inTitle: "r/popular"))
    }
}

final class ReturnToWorkTests: XCTestCase {
    func testAppOrTabSwitchChecksBeforeThePeriodicDeadline() {
        let now = Date()
        let deadline = now.addingTimeInterval(5)
        let shop = FrontWindowIdentity(id: 1, title: "Shop")
        let workTab = FrontWindowIdentity(id: 1, title: "Document")
        let workWindow = FrontWindowIdentity(id: 2, title: "Document")
        var schedule = ScreenCheckSchedule(nextCheckAt: deadline, observedWindow: shop)

        XCTAssertFalse(schedule.isDue(at: now, frontWindow: shop))
        XCTAssertTrue(schedule.isDue(at: now, frontWindow: workTab))
        XCTAssertFalse(schedule.isDue(at: now, frontWindow: workTab))
        XCTAssertTrue(schedule.isDue(at: now, frontWindow: workWindow))
        XCTAssertFalse(schedule.isDue(at: now, frontWindow: nil))
        XCTAssertTrue(schedule.isDue(at: deadline, frontWindow: workWindow))
    }

    func testSwitchRightAfterACheckWaitsForTheGap() {
        let now = Date()
        let leetCode = FrontWindowIdentity(id: 1, title: "Two Sum - LeetCode")
        let feed = FrontWindowIdentity(id: 1, title: "Home / X")
        var schedule = ScreenCheckSchedule(
            nextCheckAt: now.addingTimeInterval(5),
            observedWindow: leetCode,
            switchCheckAllowedAt: now.addingTimeInterval(1)
        )

        XCTAssertFalse(schedule.isDue(at: now, frontWindow: feed))
        XCTAssertTrue(schedule.isDue(at: now.addingTimeInterval(1), frontWindow: feed))
    }

    func testReturningToWorkReusesOnlyAFreshMatchingAssessment() {
        let start = Date()
        let work = ScreenFingerprint(windowKey: "Document", luminance: [10])
        let shop = ScreenFingerprint(windowKey: "Shop", luminance: [10])
        let focused = ScreenAssessment(verdict: .focused, activity: "Writing")
        let distracted = ScreenAssessment(verdict: .distracted, activity: "Shopping")
        var cache = ScreenAssessmentCache()
        cache.store(focused, for: work, at: start)
        cache.store(distracted, for: shop, at: start.addingTimeInterval(5))

        XCTAssertEqual(cache.assessment(for: work, at: start.addingTimeInterval(10)), focused)
        XCTAssertNil(cache.assessment(for: work, at: start.addingTimeInterval(60)))

        let changed = ScreenFingerprint(windowKey: work.windowKey, luminance: [200])
        XCTAssertNil(cache.assessment(for: changed, at: start.addingTimeInterval(10)))
        cache.store(distracted, for: changed, at: start.addingTimeInterval(11))
        XCTAssertNil(cache.assessment(for: work, at: start.addingTimeInterval(12)))
    }
}

final class GoalEditTests: XCTestCase {
    @MainActor
    func testEditingTheGoalDuringFocusUpdatesTheSession() {
        let controller = FocusController()
        controller.goal = "doing leetcode"
        controller.startFocus()
        controller.goal = "coding"

        XCTAssertEqual(controller.sessionGoal, "coding")
        controller.stop()
    }

    @MainActor
    func testURLCommandsOnlyRunAfterTheUserApproves() {
        let controller = FocusController()
        controller.goal = "my goal"
        let url = URL(string: "com.shadkhan.pomodoro://start?goal=Browse%20Reddit")!

        controller.urlCommandConfirmation = { _ in false }
        controller.handle(url)
        XCTAssertEqual(controller.goal, "my goal")
        XCTAssertNotEqual(controller.phase, .focus)

        controller.urlCommandConfirmation = { _ in true }
        controller.handle(url)
        XCTAssertEqual(controller.goal, "Browse Reddit")
        XCTAssertEqual(controller.phase, .focus)

        controller.urlCommandConfirmation = { _ in false }
        controller.handle(URL(string: "com.shadkhan.pomodoro://stop")!)
        XCTAssertEqual(controller.phase, .focus)
        controller.stop()
    }
}

final class FloatingPromptLayoutTests: XCTestCase {
    func testPromptCoversHalfTheScreenInsideTheVisibleArea() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
        let visible = CGRect(x: 0, y: 70, width: 1512, height: 879)
        let frame = FloatingPromptLayout.frame(screen: screen, visible: visible)

        XCTAssertGreaterThanOrEqual(frame.width * frame.height, screen.width * screen.height / 2)
        XCTAssertTrue(visible.contains(frame))
        XCTAssertEqual(frame.midX, visible.midX, accuracy: 0.5)
        XCTAssertEqual(frame.midY, visible.midY, accuracy: 0.5)
    }

    func testPromptFillsAVisibleAreaSmallerThanHalfTheScreen() {
        let screen = CGRect(x: 1512, y: 0, width: 1000, height: 1000)
        let visible = CGRect(x: 1512, y: 300, width: 1000, height: 400)

        XCTAssertEqual(FloatingPromptLayout.frame(screen: screen, visible: visible), visible)
    }
}
