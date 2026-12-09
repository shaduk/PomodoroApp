import AppKit
import Combine
import SwiftUI

/// A large floating card, centered on the screen and covering at least half of it,
/// for the distraction nudge and session transitions. It never takes focus from
/// the app the user is in.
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
        // The panel's frame comes from FloatingPromptLayout, not from the card's content size.
        hostingView.sizingOptions = []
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

        let mouseLocation = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main else {
            return
        }

        panel.setFrame(
            FloatingPromptLayout.frame(screen: screen.frame, visible: screen.visibleFrame),
            display: true
        )
        panel.orderFrontRegardless()
        panel.invalidateShadow()
    }
}

enum FloatingPromptLayout {
    static let screenCoverage: CGFloat = 0.5

    /// A centered frame inside the visible area (clear of the menu bar and Dock) that
    /// covers at least half of the whole screen, or all of the visible area if that's smaller.
    static func frame(screen: CGRect, visible: CGRect) -> CGRect {
        let visibleArea = visible.width * visible.height

        guard visibleArea > 0 else {
            return visible
        }

        let targetArea = screen.width * screen.height * screenCoverage
        let scale = min(1, (targetArea / visibleArea).squareRoot())
        let width = min(visible.width, (visible.width * scale).rounded(.up))
        let height = min(visible.height, (visible.height * scale).rounded(.up))

        return CGRect(
            x: visible.midX - width / 2,
            y: visible.midY - height / 2,
            width: width,
            height: height
        )
    }
}

struct FloatingPromptView: View {
    let prompt: FloatingPrompt?
    @ObservedObject var controller: FocusController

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
        VStack(spacing: 20) {
            Image(systemName: symbol)
                .font(.system(size: 96, weight: .semibold))
                .foregroundStyle(tint)

            Text(title)
                .font(.system(size: 44, weight: .bold))

            VStack(spacing: 8) {
                ForEach(lines, id: \.self) { line in
                    Text(line)
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: 12) {
                actions()
            }
            .controlSize(.extraLarge)
            .padding(.top, 12)
        }
        .multilineTextAlignment(.center)
        .lineLimit(3)
        .minimumScaleFactor(0.7)
        .frame(maxWidth: 720)
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
    }
}
