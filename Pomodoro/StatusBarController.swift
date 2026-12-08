import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusBarController {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let controller: FocusController
    private var cancellable: AnyCancellable?

    init(controller: FocusController) {
        self.controller = controller
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)

        let hostingController = NSHostingController(
            rootView: ControlPanelView(controller: controller)
        )
        hostingController.sizingOptions = [.preferredContentSize]

        popover.behavior = .transient
        popover.contentViewController = hostingController

        if let button = statusItem.button {
            button.action = #selector(togglePopover(_:))
            button.target = self
            button.imagePosition = .imageLeading
            button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
        }

        cancellable = Publishers.CombineLatest3(
            controller.$phase,
            controller.$remainingSeconds,
            controller.$pauseReason
        )
        .receive(on: RunLoop.main)
        .sink { [weak self] phase, seconds, pauseReason in
            self?.update(phase: phase, seconds: seconds, pauseReason: pauseReason)
        }
    }

    private func update(phase: PomodoroPhase, seconds: Int, pauseReason: PauseReason?) {
        guard let button = statusItem.button else {
            return
        }

        let symbolName: String
        var tint: NSColor?

        switch (phase, pauseReason) {
        case (.idle, _):
            symbolName = "timer"
        case (_, .distraction?):
            symbolName = "pause.circle.fill"
            tint = .systemOrange
        case (_, _?):
            symbolName = "pause.circle"
        case (.focus, nil):
            symbolName = "timer"
        case (.shortBreak, nil), (.longBreak, nil):
            symbolName = "cup.and.saucer.fill"
        }

        button.image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Pomodoro")
        button.contentTintColor = tint
        button.title = phase == .idle ? "" : " \(Self.clockText(seconds))"
    }

    static func clockText(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }

    @objc
    private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else {
            return
        }

        if popover.isShown {
            popover.performClose(sender)
        } else {
            controller.refresh()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}
