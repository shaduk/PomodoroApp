import AppKit
import Combine
import CoreGraphics
import Foundation
import os

enum PauseReason: Equatable {
    case user
    case distraction
    case away
}

enum ScreenCheckState: Equatable {
    case idle
    case waiting
    case off(String)
    case focused(Date)
    case distracted(Date)
    case failed(String)
}

enum FloatingPrompt: Equatable {
    case distracted(activity: String)
    case focusComplete(breakMinutes: Int, isLongBreak: Bool)
    case breakComplete
}

struct SessionSummary: Equatable {
    let focusedSeconds: TimeInterval
    let distractedSeconds: TimeInterval
    let nudges: Int

    /// Share of the session spent focused, from 0 to 100.
    var focusScore: Int {
        let total = focusedSeconds + distractedSeconds

        guard total > 0 else {
            return 100
        }

        return Int((focusedSeconds / total * 100).rounded())
    }
}

struct DailyStats: Codable, Equatable {
    var day: String
    var completedSessions = 0
    var focusedSeconds: TimeInterval = 0
}

struct ScreenCheckSchedule {
    var nextCheckAt = Date.distantFuture
    var observedWindow: FrontWindowIdentity?
    /// A window or tab switch starts a check right away, but not this soon after the last one,
    /// so a tab whose title keeps changing can't cause back-to-back checks.
    var switchCheckAllowedAt = Date.distantPast

    mutating func isDue(at now: Date, frontWindow: FrontWindowIdentity?) -> Bool {
        if let frontWindow, frontWindow != observedWindow, now >= switchCheckAllowedAt {
            observedWindow = frontWindow
            return true
        }
        return now >= nextCheckAt
    }
}

@MainActor
final class FocusController: ObservableObject {
    private static let focusedCheckInterval: TimeInterval = 5
    private static let confirmingCheckInterval: TimeInterval = 2
    private static let distractedCheckInterval: TimeInterval = 5
    private static let switchCheckGap: TimeInterval = 1

    private static let goalKey = "focusGoal"
    private static let durationsKey = "timerDurations"
    private static let todayKey = "todayStats"
    private static let didRequestScreenCaptureKey = "didRequestScreenCaptureAccess"
    private static let urlScheme = "com.shadkhan.pomodoro"

    @Published var goal: String {
        didSet {
            UserDefaults.standard.set(goal, forKey: Self.goalKey)
            applyGoalToSession()
        }
    }

    @Published var durations: TimerDurations {
        didSet {
            Self.save(durations, forKey: Self.durationsKey)
        }
    }

    @Published private(set) var phase = PomodoroPhase.idle
    @Published private(set) var pauseReason: PauseReason?
    @Published private(set) var remainingSeconds = 0
    @Published private(set) var sessionInCycle = 1
    @Published private(set) var sessionGoal = ""
    @Published private(set) var checkState = ScreenCheckState.idle
    @Published private(set) var prompt: FloatingPrompt?
    @Published private(set) var lastSummary: SessionSummary?
    @Published private(set) var today: DailyStats
    @Published private(set) var screenRecordingGranted = CGPreflightScreenCaptureAccess()
    @Published private(set) var judgeAvailability = ScreenJudge.availability

    private let judge = ScreenJudge()
    private let logger = Logger(subsystem: "com.shadkhan.Pomodoro", category: "focus")

    private var timer = PomodoroTimer()
    private var tracker = DistractionTracker()
    private var sessionID = UUID()
    private var sessionFocusLength: TimeInterval = 0
    private var assessmentCache = ScreenAssessmentCache()

    /// Replaces the confirmation dialog for URL commands; tests set it.
    var urlCommandConfirmation: ((String) -> Bool)?
    private var distractedSeconds: TimeInterval = 0
    private var distractionStartedAt: Date?
    private var nudges = 0
    private var checkSchedule = ScreenCheckSchedule()
    private var isChecking = false
    private var recheckRequested = false
    private var consecutiveFailures = 0
    private var activityToken: NSObjectProtocol?
    private var tickTask: Task<Void, Never>?
    private var promptDismissTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    init() {
        goal = UserDefaults.standard.string(forKey: Self.goalKey) ?? ""
        durations = Self.load(TimerDurations.self, forKey: Self.durationsKey) ?? TimerDurations()
        today = Self.load(DailyStats.self, forKey: Self.todayKey)
            ?? DailyStats(day: Self.dayString(for: Date()))

        observeSystemEvents()
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else {
                    return
                }

                self.tick()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    // MARK: - Actions

    func startFocus() {
        guard phase != .focus else {
            return
        }

        let now = Date()
        sessionID = UUID()
        sessionGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        sessionFocusLength = durations.length(of: .focus)
        timer.start(.focus, durations: durations, at: now)
        pauseReason = nil
        tracker.reset()
        assessmentCache = ScreenAssessmentCache()
        distractedSeconds = 0
        distractionStartedAt = nil
        nudges = 0
        consecutiveFailures = 0
        prompt = nil
        checkState = .waiting
        checkSchedule = ScreenCheckSchedule(
            nextCheckAt: now.addingTimeInterval(2),
            observedWindow: FrontWindowCapture.currentWindow
        )
        setKeepsTimerAccurate(true)

        judgeAvailability = ScreenJudge.availability
        if judgeAvailability == .ready {
            ScreenJudge.prewarm()
        }

        publishTimer(at: now)
    }

    func togglePause() {
        let now = Date()

        switch pauseReason {
        case nil:
            guard phase != .idle else {
                return
            }

            timer.pause(at: now)
            pauseReason = .user
        case .user?, .away?:
            timer.resume(at: now)
            pauseReason = nil
            requestCheck(after: 1)
        case .distraction?:
            return
        }

        publishTimer(at: now)
    }

    func stop() {
        let now = Date()

        if phase == .focus {
            closeOutDistraction(at: now)
            recordSession(
                focusedSeconds: sessionFocusLength - timer.remaining(at: now),
                completed: false
            )
        }

        timer.stop()
        resetChecks()
        prompt = nil
        setKeepsTimerAccurate(false)
        publishTimer(at: now)
    }

    func dismissPrompt() {
        if case .distracted? = prompt {
            return
        }

        prompt = nil
    }

    /// A goal edited during focus applies right away. Cached verdicts were judged against the
    /// old goal, so they're dropped.
    private func applyGoalToSession() {
        let newGoal = goal.trimmingCharacters(in: .whitespacesAndNewlines)

        guard timer.phase == .focus, newGoal != sessionGoal else {
            return
        }

        sessionGoal = newGoal
        assessmentCache = ScreenAssessmentCache()
    }

    func refresh() {
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        judgeAvailability = ScreenJudge.availability
        refreshToday()
    }

    func handle(_ url: URL) {
        guard url.scheme?.lowercased() == Self.urlScheme else {
            return
        }

        switch url.host(percentEncoded: false)?.lowercased() {
        case "start":
            let goalItem = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .queryItems?
                .first { $0.name == "goal" }
            let newGoal = goalItem?.value

            let question = newGoal.map { "Start a focus session with the goal “\($0)”?" }
                ?? "Start a focus session?"

            guard confirmURLCommand(question) else {
                return
            }

            if let newGoal {
                goal = newGoal
            }

            startFocus()
        case "stop":
            guard confirmURLCommand("Stop the current focus session?") else {
                return
            }

            stop()
        default:
            logger.error("Ignored unknown URL command")
        }
    }

    /// Any web page or app can open the URL scheme, so a command from it only runs after the
    /// user approves it.
    private func confirmURLCommand(_ question: String) -> Bool {
        if let urlCommandConfirmation {
            return urlCommandConfirmation(question)
        }

        NSApp.activate(ignoringOtherApps: true)

        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "Another app or web page asked Pomodoro to do this."
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: - Screen Recording permission

    /// Shows the system prompt once per install. The request is also what lists
    /// the app in Screen Recording settings.
    func requestScreenRecordingAccessOnFirstLaunch() {
        let defaults = UserDefaults.standard
        screenRecordingGranted = CGPreflightScreenCaptureAccess()

        guard !screenRecordingGranted,
              !defaults.bool(forKey: Self.didRequestScreenCaptureKey) else {
            return
        }

        defaults.set(true, forKey: Self.didRequestScreenCaptureKey)
        _ = CGRequestScreenCaptureAccess()
    }

    func openScreenRecordingSettings() {
        // Re-lists the app if its entry was removed; macOS shows no prompt after a denial.
        _ = CGRequestScreenCaptureAccess()

        if let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        ) {
            NSWorkspace.shared.open(url)
        }
    }

    func quitAndReopen() {
        let relaunch = Process()
        relaunch.executableURL = URL(fileURLWithPath: "/bin/sh")
        relaunch.arguments = [
            "-c",
            "sleep 0.75; /usr/bin/open \"$1\"",
            "PomodoroRelaunch",
            Bundle.main.bundleURL.path
        ]

        do {
            try relaunch.run()
            NSApplication.shared.terminate(nil)
        } catch {
            logger.error("Relaunch failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: - Timer

    private func tick() {
        let now = Date()

        if timer.isFinished(at: now) {
            finishPhase(at: now)
        }

        publishTimer(at: now)

        // The front window is compared every second, so switching tabs starts a check right away
        // instead of waiting for the periodic one.
        if timer.phase == .focus,
           pauseReason != .user,
           pauseReason != .away,
           !isChecking,
           checkSchedule.isDue(at: now, frontWindow: FrontWindowCapture.currentWindow) {
            isChecking = true
            Task { [weak self] in
                await self?.runCheck()
            }
        }
    }

    private func publishTimer(at now: Date) {
        if phase != timer.phase {
            phase = timer.phase
        }

        let seconds = Int(timer.remaining(at: now).rounded(.up))
        if remainingSeconds != seconds {
            remainingSeconds = seconds
        }

        if sessionInCycle != timer.sessionInCycle {
            sessionInCycle = timer.sessionInCycle
        }
    }

    private func finishPhase(at now: Date) {
        let finishedPhase = timer.phase

        if finishedPhase == .focus {
            closeOutDistraction(at: now)
            recordSession(focusedSeconds: sessionFocusLength, completed: true)
        }

        timer.finishPhase(durations: durations, at: now)
        resetChecks()

        switch finishedPhase {
        case .focus:
            prompt = .focusComplete(
                breakMinutes: Int(durations.length(of: timer.phase) / 60),
                isLongBreak: timer.phase == .longBreak
            )
            NSSound(named: "Glass")?.play()
            dismissPrompt(after: 10)
        case .shortBreak, .longBreak:
            prompt = .breakComplete
            NSSound(named: "Hero")?.play()
            setKeepsTimerAccurate(false)
        case .idle:
            break
        }
    }

    private func recordSession(focusedSeconds: TimeInterval, completed: Bool) {
        let focusedSeconds = max(0, focusedSeconds)

        lastSummary = SessionSummary(
            focusedSeconds: focusedSeconds,
            distractedSeconds: distractedSeconds,
            nudges: nudges
        )

        refreshToday()
        today.focusedSeconds += focusedSeconds

        if completed {
            today.completedSessions += 1
        }

        Self.save(today, forKey: Self.todayKey)
    }

    private func refreshToday() {
        let day = Self.dayString(for: Date())

        if today.day != day {
            today = DailyStats(day: day)
            Self.save(today, forKey: Self.todayKey)
        }
    }

    private func dismissPrompt(after seconds: TimeInterval) {
        let shownPrompt = prompt
        promptDismissTask?.cancel()
        promptDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))

            guard !Task.isCancelled, let self, self.prompt == shownPrompt else {
                return
            }

            self.prompt = nil
        }
    }

    /// Keeps macOS from napping the app, so the countdown and checks stay on time.
    private func setKeepsTimerAccurate(_ enabled: Bool) {
        if enabled, activityToken == nil {
            activityToken = ProcessInfo.processInfo.beginActivity(
                options: .userInitiatedAllowingIdleSystemSleep,
                reason: "A Pomodoro timer is running."
            )
        } else if !enabled, let activityToken {
            ProcessInfo.processInfo.endActivity(activityToken)
            self.activityToken = nil
        }
    }

    // MARK: - Screen checks

    private func runCheck() async {
        let checkedSession = sessionID

        defer {
            finishCheck()
        }

        screenRecordingGranted = CGPreflightScreenCaptureAccess()
        guard screenRecordingGranted else {
            checkState = .off("Allow Screen Recording to turn on screen checks.")
            return
        }

        judgeAvailability = ScreenJudge.availability
        if case .unavailable(let message) = judgeAvailability {
            checkState = .off(message)
            return
        }

        guard let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return
        }

        do {
            guard let snapshot = try await FrontWindowCapture.capture(of: app) else {
                return
            }

            let result = try await assessment(for: snapshot)

            // The session may have ended or restarted while the model was running.
            guard checkedSession == sessionID, timer.phase == .focus else {
                return
            }

            // Drop the verdict if you switched apps, windows, or tabs while the model was running.
            // Scrolling the same page keeps it, so a feed you keep scrolling is still caught.
            guard FrontWindowCapture.currentWindow == snapshot.window else {
                logger.info("Screen check discarded: the front window changed")
                requestCheck(after: 0)
                return
            }

            guard checkedSession == sessionID,
                  timer.phase == .focus,
                  pauseReason != .user,
                  pauseReason != .away else {
                return
            }

            consecutiveFailures = 0
            if result.wasGenerated {
                assessmentCache.store(result.assessment, for: snapshot.fingerprint)
            }
            checkSchedule.observedWindow = snapshot.window
            apply(result.assessment)
        } catch {
            guard checkedSession == sessionID else {
                return
            }

            consecutiveFailures += 1
            checkState = .failed(
                ScreenJudge.isRateLimit(error)
                    ? "macOS is limiting screen checks. Retrying soon."
                    : "Couldn't check the screen. Retrying soon."
            )
            logger.error("Screen check failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func assessment(
        for snapshot: FrontWindowSnapshot
    ) async throws -> (assessment: ScreenAssessment, wasGenerated: Bool) {
        if let cached = assessmentCache.assessment(for: snapshot.fingerprint) {
            return (cached, false)
        }

        let start = ProcessInfo.processInfo.systemUptime
        let assessment = try await judge.assess(snapshot, goal: sessionGoal)
        let milliseconds = Int((ProcessInfo.processInfo.systemUptime - start) * 1000)
        let verdict = assessment.verdict == .focused ? "focused" : "distracted"

        logger.info("Screen check: \(verdict, privacy: .public) in \(milliseconds, privacy: .public) ms")
        return (assessment, true)
    }

    private func apply(_ assessment: ScreenAssessment) {
        let now = Date()
        checkState = assessment.verdict == .focused ? .focused(now) : .distracted(now)

        switch tracker.record(assessment.verdict) {
        case .becameDistracted?:
            beginDistraction(activity: assessment.activity, at: now)
        case .becameFocused?:
            endDistraction(at: now)
        case nil:
            if case .distracted? = prompt {
                prompt = .distracted(activity: assessment.activity)
            }
        }
    }

    private func beginDistraction(activity: String, at now: Date) {
        guard pauseReason == nil else {
            return
        }

        timer.pause(at: now)
        pauseReason = .distraction
        distractionStartedAt = now
        nudges += 1
        prompt = .distracted(activity: activity)
        publishTimer(at: now)
    }

    private func endDistraction(at now: Date) {
        guard pauseReason == .distraction else {
            return
        }

        closeOutDistraction(at: now)
        timer.resume(at: now)
        pauseReason = nil

        if case .distracted? = prompt {
            prompt = nil
        }

        publishTimer(at: now)
    }

    private func closeOutDistraction(at now: Date) {
        guard let distractionStartedAt else {
            return
        }

        distractedSeconds += now.timeIntervalSince(distractionStartedAt)
        self.distractionStartedAt = nil
    }

    private func finishCheck() {
        isChecking = false

        guard timer.phase == .focus else {
            return
        }

        let interval: TimeInterval
        if tracker.isDistracted {
            interval = Self.distractedCheckInterval
        } else if tracker.isAwaitingConfirmation {
            interval = Self.confirmingCheckInterval
        } else {
            interval = Self.focusedCheckInterval
        }

        let backoff = pow(2, Double(min(consecutiveFailures, 4)))
        let delay = recheckRequested ? 1 : min(120, interval * backoff)
        let now = Date()
        recheckRequested = false
        checkSchedule.nextCheckAt = now.addingTimeInterval(delay)
        checkSchedule.switchCheckAllowedAt = now.addingTimeInterval(Self.switchCheckGap)
    }

    private func requestCheck(after delay: TimeInterval) {
        guard timer.phase == .focus else {
            return
        }

        if isChecking {
            recheckRequested = true
        } else {
            checkSchedule.nextCheckAt = min(checkSchedule.nextCheckAt, Date().addingTimeInterval(delay))
        }
    }

    private func resetChecks() {
        pauseReason = nil
        tracker.reset()
        assessmentCache = ScreenAssessmentCache()
        distractionStartedAt = nil
        checkSchedule = ScreenCheckSchedule()
        checkState = .idle
    }

    // MARK: - System events

    private func observeSystemEvents() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()

        observers = [
            workspace.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.requestCheck(after: 1.5)
                }
            },
            workspace.addObserver(
                forName: NSWorkspace.willSleepNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.userWentAway()
                }
            },
            workspace.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    if !Self.isScreenLocked {
                        self?.userCameBack()
                    }
                }
            },
            distributed.addObserver(
                forName: Notification.Name("com.apple.screenIsLocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.userWentAway()
                }
            },
            distributed.addObserver(
                forName: Notification.Name("com.apple.screenIsUnlocked"),
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.userCameBack()
                }
            }
        ]
    }

    /// Focus time stops while the Mac is asleep or locked; breaks keep running.
    private func userWentAway() {
        guard timer.phase == .focus, pauseReason == nil else {
            return
        }

        let now = Date()
        timer.pause(at: now)
        pauseReason = .away
        publishTimer(at: now)
    }

    private func userCameBack() {
        guard pauseReason == .away else {
            return
        }

        let now = Date()
        timer.resume(at: now)
        pauseReason = nil
        requestCheck(after: 2)
        publishTimer(at: now)
    }

    private static var isScreenLocked: Bool {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        return session?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    // MARK: - Persistence

    private static func load<Value: Decodable>(_ type: Value.Type, forKey key: String) -> Value? {
        guard let data = UserDefaults.standard.data(forKey: key) else {
            return nil
        }

        return try? JSONDecoder().decode(type, from: data)
    }

    private static func save<Value: Encodable>(_ value: Value, forKey key: String) {
        guard let data = try? JSONEncoder().encode(value) else {
            return
        }

        UserDefaults.standard.set(data, forKey: key)
    }

    private static func dayString(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }
}
