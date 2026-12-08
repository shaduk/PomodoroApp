import AppKit
import Combine
import SwiftUI

/// A small floating card at the top of the screen for the distraction nudge and
/// session transitions. It never takes focus from the app the user is in.
@MainActor
final class FloatingPanelController {
    private let panel: NSPanel
    private let hostingView: NSHostingView<FloatingPromptView>
    private let controller: FocusController
    private var cancellable: AnyCancellable?

    init(controller: FocusController) {
        self.controller = controller
        hostingView = NSHostingView(rootView: FloatingPromptView(prompt: nil, controller: controller))
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 380, height: 160),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.contentView = hostingView

        cancellable = controller.$prompt
            .receive(on: RunLoop.main)
            .sink { [weak self] prompt in
                self?.show(prompt)
            }
    }

    private func show(_ prompt: FloatingPrompt?) {
        guard let prompt else {
            panel.orderOut(nil)
            return
        }

        hostingView.rootView = FloatingPromptView(prompt: prompt, controller: controller)
        hostingView.layoutSubtreeIfNeeded()

        let size = hostingView.fittingSize
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouseLocation, $0.frame, false) }
            ?? NSScreen.main

        guard let visibleFrame = screen?.visibleFrame else {
            return
        }

        panel.setFrame(
            NSRect(
                x: visibleFrame.midX - size.width / 2,
                y: visibleFrame.maxY - size.height - 12,
                width: size.width,
                height: size.height
            ),
            display: true
        )
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }
}

struct FloatingPromptView: View {
    let prompt: FloatingPrompt?
    let controller: FocusController

    var body: some View {
        switch prompt {
        case .distracted(let activity)?:
            card(
                symbol: "pause.circle.fill",
                tint: .orange,
                title: "Back to work?",
                lines: distractionLines(activity: activity)
            ) {
                Button("Stop session") {
                    controller.stop()
                }
            }
        case .focusComplete(let breakMinutes, let isLongBreak)?:
            card(
                symbol: "checkmark.circle.fill",
                tint: .green,
                title: "Focus session complete",
                lines: ["Take a \(breakMinutes)-minute \(isLongBreak ? "long " : "")break."]
            ) {
                Button("OK") {
                    controller.dismissPrompt()
                }
            }
        case .breakComplete?:
            card(
                symbol: "cup.and.saucer.fill",
                tint: .brown,
                title: "Break's over",
                lines: ["Ready for the next focus session?"]
            ) {
                Button("Start focus") {
                    controller.startFocus()
                }
                .buttonStyle(.borderedProminent)

                Button("Not now") {
                    controller.dismissPrompt()
                }
            }
        case nil:
            EmptyView()
        }
    }

    private func distractionLines(activity: String) -> [String] {
        var lines = ["Your focus timer is paused until you're back on task."]

        if !controller.sessionGoal.isEmpty {
            lines.append("You're working on “\(controller.sessionGoal)”.")
        }

        if !activity.isEmpty {
            lines.append("This looks like: \(activity).")
        }

        return lines
    }

    private func card<Actions: View>(
        symbol: String,
        tint: Color,
        title: String,
        lines: [String],
        @ViewBuilder actions: () -> Actions
    ) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 30, weight: .semibold))
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)

                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                HStack {
                    actions()
                }
                .controlSize(.regular)
                .padding(.top, 4)
            }
        }
        .padding(18)
        .frame(width: 380, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
