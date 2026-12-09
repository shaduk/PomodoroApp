import AppKit
import SwiftUI

struct ControlPanelView: View {
    @ObservedObject var controller: FocusController

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header

            switch controller.phase {
            case .idle:
                idleContent
            case .focus:
                focusContent
            case .shortBreak, .longBreak:
                breakContent
            }

            Divider()
            screenCheckNotice

            HStack {
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            }
        }
        .padding(18)
        .frame(width: 300)
    }

    private var header: some View {
        HStack {
            Text("Pomodoro")
                .font(.headline)
            Spacer()
            Text(phaseLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
        }
    }

    private var phaseLabel: String {
        switch controller.phase {
        case .idle:
            return ""
        case .focus:
            return "FOCUS · \(controller.sessionInCycle) OF \(TimerDurations.focusSessionsPerLongBreak)"
        case .shortBreak:
            return "SHORT BREAK"
        case .longBreak:
            return "LONG BREAK"
        }
    }

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField("What are you working on?", text: $controller.goal)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    controller.startFocus()
                }

            Button {
                controller.startFocus()
            } label: {
                Label("Start focus · \(controller.durations.focusMinutes) min", systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            stats

            DisclosureGroup("Timer lengths") {
                VStack(alignment: .leading, spacing: 6) {
                    Stepper(
                        "Focus: \(controller.durations.focusMinutes) min",
                        value: $controller.durations.focusMinutes,
                        in: 5...90,
                        step: 5
                    )
                    Stepper(
                        "Short break: \(controller.durations.shortBreakMinutes) min",
                        value: $controller.durations.shortBreakMinutes,
                        in: 1...30
                    )
                    Stepper(
                        "Long break: \(controller.durations.longBreakMinutes) min",
                        value: $controller.durations.longBreakMinutes,
                        in: 5...60,
                        step: 5
                    )
                }
                .padding(.top, 4)
            }
            .font(.callout)
        }
    }

    @ViewBuilder
    private var stats: some View {
        let today = controller.today
        let sessionWord = today.completedSessions == 1 ? "session" : "sessions"

        Text("Today: \(today.completedSessions) \(sessionWord) · \(Int(today.focusedSeconds / 60)) min focused")
            .font(.caption)
            .foregroundStyle(.secondary)

        if let summary = controller.lastSummary {
            let nudgeWord = summary.nudges == 1 ? "nudge" : "nudges"

            Text("Last session: \(summary.focusScore)% focused · \(summary.nudges) \(nudgeWord)")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var focusContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            clock

            Label {
                TextField("What are you working on?", text: $controller.goal)
                    .textFieldStyle(.roundedBorder)
            } icon: {
                Image(systemName: "target")
            }
            .font(.callout)

            focusStatus
                .font(.callout)

            HStack {
                if controller.pauseReason != .distraction {
                    Button(controller.pauseReason == nil ? "Pause" : "Resume") {
                        controller.togglePause()
                    }
                }

                Button("Stop") {
                    controller.stop()
                }
            }
            .controlSize(.large)
        }
    }

    private var breakContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            clock

            Text("Step away from the screen. Screen checks are off during breaks.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button("Start focus now") {
                    controller.startFocus()
                }
                .buttonStyle(.borderedProminent)

                Button("Stop") {
                    controller.stop()
                }
            }
            .controlSize(.large)
        }
    }

    private var clock: some View {
        Text(StatusBarController.clockText(controller.remainingSeconds))
            .font(.system(size: 44, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(controller.pauseReason == nil ? .primary : .secondary)
    }

    @ViewBuilder
    private var focusStatus: some View {
        switch controller.pauseReason {
        case .distraction?:
            Label("Paused — this looks off-task", systemImage: "pause.circle.fill")
                .foregroundStyle(.orange)
        case .user?:
            Label("Paused", systemImage: "pause.circle")
                .foregroundStyle(.secondary)
        case .away?:
            Label("Paused while you're away", systemImage: "moon.zzz")
                .foregroundStyle(.secondary)
        case nil:
            checkStatus
        }
    }

    @ViewBuilder
    private var checkStatus: some View {
        switch controller.checkState {
        case .idle, .waiting:
            Label("Checking your screen…", systemImage: "eye")
                .foregroundStyle(.secondary)
        case .focused(let date):
            Label {
                Text("On track · checked \(date, style: .relative) ago")
            } icon: {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            }
        case .distracted:
            Label("Looks off-task — checking again", systemImage: "exclamationmark.circle")
                .foregroundStyle(.orange)
        case .off(let message), .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var screenCheckNotice: some View {
        if !controller.screenRecordingGranted {
            VStack(alignment: .leading, spacing: 8) {
                Label(
                    "Screen checks need Screen Recording permission. Enable Pomodoro, then quit and reopen.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)

                HStack {
                    Button("Open Settings") {
                        controller.openScreenRecordingSettings()
                    }
                    Button("Quit & Reopen") {
                        controller.quitAndReopen()
                    }
                }
                .controlSize(.small)
            }
        } else if case .unavailable(let message) = controller.judgeAvailability {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Label(
                "Apple Intelligence checks your screen on this Mac. Screenshots are never saved or sent anywhere.",
                systemImage: "lock.shield.fill"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}
