import AppKit
import SwiftUI
import Combine

extension Notification.Name {
    /// Posted when the Dashboard should reload its data — on refocus, and on the
    /// shared periodic timer while the window is visible. DashboardView doesn't
    /// own a timer itself: since its NSWindow is reused (never destroyed) after
    /// first opened, SwiftUI's onAppear/onDisappear won't fire again on
    /// hide/show, so scheduling lives here in MenuBarController instead, which
    /// already knows the window's visibility.
    static let dashboardShouldRefresh = Notification.Name("dashboardShouldRefresh")

    /// Posted when the Dashboard is opened from a closed/hidden state — jumps
    /// back to today regardless of whatever day was last being viewed, so
    /// reopening it always starts from "today" rather than wherever you left
    /// off browsing history. Deliberately NOT posted when the window was
    /// already visible and you're just refocusing it (e.g. Cmd+D again while
    /// mid-review of a past day) — that would be disruptive rather than helpful.
    static let dashboardShouldResetToToday = Notification.Name("dashboardShouldResetToToday")
}

/// Owns the NSStatusItem, its dropdown menu, and the (lazily created) Dashboard /
/// Settings windows. This is the only AppKit chrome the app has — everything else
/// is SwiftUI hosted inside plain NSWindows.
final class MenuBarController: NSObject, NSMenuDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var cancellables = Set<AnyCancellable>()
    private var summaryRefreshTimer: Timer?

    private var dashboardWindow: NSWindow?
    private var settingsWindow: NSWindow?

    private let summaryItem = NSMenuItem()
    private let statusLabelItem = NSMenuItem()
    private let pauseResumeItem = NSMenuItem()
    private let recordItem = NSMenuItem()
    private var isRecordingMeeting = false

    func setup() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        updateIcon(for: .tracking)

        let menu = NSMenu()
        menu.delegate = self

        summaryItem.isEnabled = false
        menu.addItem(summaryItem)

        statusLabelItem.isEnabled = false
        menu.addItem(statusLabelItem)
        menu.addItem(.separator())

        pauseResumeItem.title = "Pause Tracking"
        pauseResumeItem.image = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: nil)
        pauseResumeItem.target = self
        pauseResumeItem.action = #selector(togglePause)
        menu.addItem(pauseResumeItem)

        recordItem.title = "Record Meeting"
        recordItem.image = NSImage(systemSymbolName: "record.circle", accessibilityDescription: nil)
        recordItem.target = self
        recordItem.action = #selector(toggleMeetingRecording)
        menu.addItem(recordItem)

        let dashboardItem = NSMenuItem(title: "Open Dashboard…", action: #selector(openDashboard), keyEquivalent: "d")
        dashboardItem.image = NSImage(systemSymbolName: "chart.bar.doc.horizontal", accessibilityDescription: nil)
        dashboardItem.target = self
        menu.addItem(dashboardItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit ActivityTracker", action: #selector(quit), keyEquivalent: "q")
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: nil)
        quitItem.target = self
        menu.addItem(quitItem)

        menu.addItem(.separator())
        let creditItem = NSMenuItem(title: "Developed by QAble", action: nil, keyEquivalent: "")
        creditItem.isEnabled = false
        menu.addItem(creditItem)

        statusItem.menu = menu

        TrackingCoordinator.shared.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] status in
                self?.updateIcon(for: status)
                self?.statusLabelItem.title = "● \(status.rawValue)"
                self?.pauseResumeItem.title = status == .paused ? "Resume Tracking" : "Pause Tracking"
                self?.pauseResumeItem.image = NSImage(
                    systemSymbolName: status == .paused ? "play.fill" : "pause.fill",
                    accessibilityDescription: nil
                )
            }
            .store(in: &cancellables)

        MeetingNotes.shared.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self else { return }
                switch state {
                case .idle:
                    self.isRecordingMeeting = false
                    self.recordItem.title = "Record Meeting"
                    self.recordItem.isEnabled = true
                case .recording:
                    self.isRecordingMeeting = true
                    self.recordItem.title = "Stop Recording & Create Minutes"
                    self.recordItem.isEnabled = true
                case .processing(let step):
                    self.isRecordingMeeting = false
                    self.recordItem.title = step
                    self.recordItem.isEnabled = false
                }
                self.updateIcon(for: TrackingCoordinator.shared.status)
            }
            .store(in: &cancellables)

        NotificationCenter.default.addObserver(forName: .showMeetingNotes, object: nil, queue: .main) { [weak self] _ in
            SettingsRouter.openMeetings = true
            self?.openSettings()
        }

        refreshSummary()
        summaryRefreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            self?.refreshSummary()
            // Only nudge the Dashboard to reload while it's actually visible —
            // no point re-querying the DB for a window nobody's looking at.
            if self?.dashboardWindow?.isVisible == true {
                NotificationCenter.default.post(name: .dashboardShouldRefresh, object: nil)
            }
        }
    }

    private func refreshSummary() {
        let seconds = ActivityStore.shared.appTimeSummary(on: Date()).reduce(0) { $0 + $1.totalSeconds }
        summaryItem.title = "Today: \(formatDuration(seconds)) tracked"
    }

    /// Refresh immediately on refocus — so reopening the Dashboard (or clicking
    /// back into it) never shows stale data while waiting for the next periodic tick.
    func windowDidBecomeKey(_ notification: Notification) {
        guard (notification.object as? NSWindow) === dashboardWindow else { return }
        NotificationCenter.default.post(name: .dashboardShouldRefresh, object: nil)
    }

    /// A single colored dot. Deliberately NOT a template NSImage: a custom
    /// composited icon risks rendering invisibly against the menu bar in one of the
    /// two appearance modes without a way to visually verify it here, whereas a
    /// colored attributed title always renders in its true color regardless of menu
    /// bar tint.
    private func updateIcon(for status: TrackingStatus) {
        let color: NSColor
        switch status {
        case .tracking: color = .systemGreen
        case .idle: color = .systemYellow
        case .paused: color = .systemRed
        }
        guard let button = statusItem.button else { return }

        let attributed = NSMutableAttributedString(
            string: "●",
            attributes: [.foregroundColor: color, .font: NSFont.systemFont(ofSize: 15, weight: .bold)]
        )
        if isRecordingMeeting {
            attributed.append(NSAttributedString(
                string: " REC",
                attributes: [.foregroundColor: NSColor.systemRed, .font: NSFont.systemFont(ofSize: 11, weight: .bold)]
            ))
        }
        statusItem.length = isRecordingMeeting ? NSStatusItem.variableLength : NSStatusItem.squareLength
        button.image = nil
        button.attributedTitle = attributed
        button.toolTip = "ActivityTracker — \(status.rawValue)"
    }

    @objc private func toggleMeetingRecording() {
        if isRecordingMeeting { MeetingNotes.shared.stop() } else { MeetingNotes.shared.start() }
    }

    @objc private func togglePause() {
        TrackingCoordinator.shared.togglePause()
    }

    @objc private func openDashboard() {
        // A freshly-created window isn't visible yet either, so this correctly
        // covers both "never opened before" and "opened, then closed" — both
        // should reset to today; only "already open, just refocusing" shouldn't.
        let wasVisible = dashboardWindow?.isVisible ?? false

        if dashboardWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = "Activity Dashboard"
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = NSHostingView(rootView: DashboardView())
            window.center()
            dashboardWindow = window
        }
        if !wasVisible {
            NotificationCenter.default.post(name: .dashboardShouldResetToToday, object: nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        dashboardWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func openSettings() {
        if settingsWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 620, height: 460),
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView())
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        TrackingCoordinator.shared.shutdown()
        NSApp.terminate(nil)
    }
}
