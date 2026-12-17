import SwiftUI
import AppKit
import ApplicationServices
import CoreGraphics

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case screenshots = "Screenshots"
    case excludedApps = "Excluded Apps"
    case permissions = "Permissions"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .screenshots: return "camera.viewfinder"
        case .excludedApps: return "eye.slash"
        case .permissions: return "lock.shield"
        }
    }
}

struct SettingsView: View {
    @State private var selection: SettingsSection? = .general

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.rawValue, systemImage: section.systemImage)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(170)
        } detail: {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.spacing) {
                    switch selection ?? .general {
                    case .general: GeneralSettingsPane()
                    case .screenshots: ScreenshotSettingsPane()
                    case .excludedApps: ExcludedAppsPane()
                    case .permissions: PermissionsPane()
                    }
                }
                .padding(DS.spacingLarge)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(selection?.rawValue ?? "Settings")
        }
        .frame(width: 620, height: 460)
    }
}

private struct GeneralSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var launchAtLogin = LaunchAtLogin.isEnabled

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Startup", systemImage: "power")
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Launch ActivityTracker at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        LaunchAtLogin.setEnabled(newValue)
                        launchAtLogin = LaunchAtLogin.isEnabled
                    }
                ))
                .toggleStyle(.switch)
                Text("Starts tracking automatically when you log in to your Mac, so you never have to remember to open it.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .card()
            .onAppear { launchAtLogin = LaunchAtLogin.isEnabled }

            SectionHeader(title: "Idle Detection", systemImage: "moon.zzz")
            VStack(alignment: .leading, spacing: 10) {
                Text("Tracking auto-pauses after this much time with no keyboard/mouse activity, and logs the gap as idle time.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack {
                    Slider(value: $settings.idleThresholdSeconds, in: 30...900, step: 30)
                    Text(formatDuration(settings.idleThresholdSeconds))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .card()

            SectionHeader(title: "Idle Resume Prompt", systemImage: "arrow.uturn.backward.circle")
            VStack(alignment: .leading, spacing: 10) {
                Toggle("Ask when I return from a long idle stretch", isOn: $settings.idlePromptEnabled)
                    .toggleStyle(.switch)
                Text("If you've been idle longer than this, a small popup asks whether to count that time as work (attributed to whatever app you were in before) or leave it as idle. Ignoring it defaults to idle — nothing changes.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack {
                    Slider(value: $settings.idlePromptThresholdSeconds, in: 60...1800, step: 60)
                        .disabled(!settings.idlePromptEnabled)
                    Text(formatDuration(settings.idlePromptThresholdSeconds))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .card()

            SectionHeader(title: "Dashboard Timeline", systemImage: "chart.bar.doc.horizontal")
            VStack(alignment: .leading, spacing: 10) {
                Text("The hour range the timeline bar visually spans. Doesn't affect Tracked Time or any other totals — just how the bar itself is drawn, so the hours you actually work aren't squeezed into a sliver next to a mostly-empty overnight stretch.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                HStack {
                    Text("From").font(.system(size: 12)).frame(width: 40, alignment: .leading)
                    Slider(value: $settings.timelineStartHour, in: 0...22, step: 1)
                    Text(hourLabel(settings.timelineStartHour))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .frame(width: 56, alignment: .trailing)
                }
                HStack {
                    Text("To").font(.system(size: 12)).frame(width: 40, alignment: .leading)
                    Slider(
                        value: $settings.timelineEndHour,
                        in: (settings.timelineStartHour + 1)...23,
                        step: 1
                    )
                    Text(hourLabel(settings.timelineEndHour))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .card()
        }
    }

    private func hourLabel(_ hour: Double) -> String {
        let h = Int(hour) % 24
        if h == 0 { return "12am" }
        if h == 12 { return "12pm" }
        return h < 12 ? "\(h)am" : "\(h - 12)pm"
    }
}

private struct ScreenshotSettingsPane: View {
    @ObservedObject private var settings = AppSettings.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Periodic Screenshots", systemImage: "camera.viewfinder")
            VStack(alignment: .leading, spacing: 12) {
                Toggle("Capture periodic screenshots", isOn: Binding(
                    get: { settings.screenshotsEnabled },
                    set: { newValue in
                        settings.screenshotsEnabled = newValue
                        TrackingCoordinator.shared.applyScreenshotSetting()
                    }
                ))
                .toggleStyle(.switch)

                Text("Off by default — this is the most sensitive feature. When on, one screenshot is captured at a random moment within each interval below and saved locally under ~/Library/Application Support/ActivityTracker/screenshots/. Nothing is ever uploaded.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                HStack {
                    Text("Every")
                        .font(.system(size: 12))
                    Slider(value: Binding(
                        get: { settings.screenshotIntervalMinutes },
                        set: { newValue in
                            settings.screenshotIntervalMinutes = newValue
                            if settings.screenshotsEnabled {
                                TrackingCoordinator.shared.applyScreenshotSetting()
                            }
                        }
                    ), in: 1...60, step: 1)
                    .disabled(!settings.screenshotsEnabled)
                    Text("\(Int(settings.screenshotIntervalMinutes)) min")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .card()
        }
    }
}

private struct ExcludedAppsPane: View {
    @ObservedObject private var settings = AppSettings.shared
    @State private var newExcludedApp: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Never Track These Apps", systemImage: "eye.slash")
            VStack(alignment: .leading, spacing: 12) {
                Text("Apps listed here are never tracked — no time interval, window title, URL, or screenshot is recorded while they're frontmost.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                HStack {
                    TextField("App name (e.g. 1Password)", text: $newExcludedApp)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addExcludedApp)
                    Button("Add", action: addExcludedApp)
                        .disabled(newExcludedApp.trimmingCharacters(in: .whitespaces).isEmpty)
                }

                if settings.excludedApps.isEmpty {
                    Text("No apps excluded.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 8)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(settings.excludedApps.enumerated()), id: \.element) { index, app in
                            if index > 0 { Divider() }
                            HStack {
                                Image(systemName: "app.dashed").foregroundStyle(.secondary)
                                Text(app).font(.system(size: 12))
                                Spacer()
                                Button {
                                    settings.excludedApps.removeAll { $0 == app }
                                } label: {
                                    Image(systemName: "minus.circle.fill")
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.vertical, 6)
                        }
                    }
                }
            }
            .card()
        }
    }

    private func addExcludedApp() {
        let trimmed = newExcludedApp.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !settings.excludedApps.contains(trimmed) else { return }
        settings.excludedApps.append(trimmed)
        newExcludedApp = ""
    }
}

private struct PermissionsPane: View {
    @State private var accessibilityGranted = AXIsProcessTrusted()
    @State private var screenRecordingGranted = CGPreflightScreenCaptureAccess()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "System Permissions", systemImage: "lock.shield")
            VStack(alignment: .leading, spacing: 14) {
                Text("Each feature below needs a one-time grant in System Settings — on THIS Mac specifically. Permissions don't transfer with the code: if a teammate builds and runs this on their own machine, they need to grant these separately, or that feature will silently do nothing for them.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                PermissionRow(
                    icon: "accessibility",
                    name: "Accessibility",
                    detail: "Window titles for non-browser apps; meeting detection",
                    status: accessibilityGranted ? .granted : .notGranted
                )
                PermissionRow(icon: "keyboard", name: "Input Monitoring", detail: "Per-minute activity score", status: .unknown(
                    "No reliable way to check this without attempting it. If the Dashboard's activity score stays 0 despite typing/clicking, this is likely the cause."
                ))
                PermissionRow(icon: "safari", name: "Automation (Chrome)", detail: "Browser tab URL & title", status: .unknown(
                    "No reliable way to check this without attempting it. If Chrome time shows with no domain breakdown, this is likely the cause."
                ))
                PermissionRow(
                    icon: "camera",
                    name: "Screen Recording",
                    detail: "Optional periodic screenshots",
                    status: screenRecordingGranted ? .granted : .notGranted
                )

                HStack {
                    Button("Open Privacy & Security Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button("Recheck") {
                        accessibilityGranted = AXIsProcessTrusted()
                        screenRecordingGranted = CGPreflightScreenCaptureAccess()
                    }
                }
                .padding(.top, 4)
            }
            .card()
        }
    }
}

private enum PermissionStatus {
    case granted
    case notGranted
    case unknown(String)
}

private struct PermissionRow: View {
    let icon: String
    let name: String
    let detail: String
    var status: PermissionStatus? = nil

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text(name).font(.system(size: 12, weight: .medium))
                    if let status {
                        badge(for: status)
                    }
                }
                Text(detail).font(.system(size: 11)).foregroundStyle(.secondary)
                if case .unknown(let hint)? = status {
                    Text(hint).font(.system(size: 10)).foregroundStyle(.tertiary)
                }
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func badge(for status: PermissionStatus) -> some View {
        switch status {
        case .granted:
            Label("Granted", systemImage: "checkmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.green)
        case .notGranted:
            Label("Not Granted", systemImage: "xmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.red)
        case .unknown:
            Label("Unknown", systemImage: "questionmark.circle.fill")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
        }
    }
}
