import SwiftUI
import AppKit
import ApplicationServices
import CoreGraphics

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case screenshots = "Screenshots"
    case email = "Email Report"
    case excludedApps = "Excluded Apps"
    case permissions = "Permissions"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .screenshots: return "camera.viewfinder"
        case .email: return "envelope"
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
                    case .email: EmailReportPane()
                    case .excludedApps: ExcludedAppsPane()
                    case .permissions: PermissionsPane()
                    }
                }
                .padding(DS.spacingLarge)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(selection?.rawValue ?? "Settings")
        }
        .frame(width: 620, height: 520)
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

private struct EmailReportPane: View {
    @AppStorage("emailReportFrom") private var from: String = ""
    @AppStorage("emailReportTo") private var to: String = ""
    @State private var password: String = ""
    @State private var day: Date = Date()
    @State private var isSending = false
    @State private var statusText: String?
    @State private var statusIsError = false
    @ObservedObject private var scheduler = ReportScheduler.shared

    private var scheduleTime: Binding<Date> {
        Binding(
            get: { Calendar.current.date(bySettingHour: scheduler.hour, minute: scheduler.minute, second: 0, of: Date()) ?? Date() },
            set: {
                let c = Calendar.current.dateComponents([.hour, .minute], from: $0)
                scheduler.hour = c.hour ?? 9
                scheduler.minute = c.minute ?? 0
            }
        )
    }

    @ViewBuilder
    private var scheduleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Send yesterday's report automatically every day", isOn: $scheduler.enabled)
                .toggleStyle(.switch)
            HStack {
                Text("Send at").font(.system(size: 12))
                DatePicker("", selection: scheduleTime, displayedComponents: .hourAndMinute)
                    .labelsHidden()
                    .disabled(!scheduler.enabled)
            }
            Text("ActivityTracker must be running (it starts at login). If your Mac is asleep at that time, the report goes out as soon as it wakes.")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
            if !scheduler.lastStatus.isEmpty {
                Text("Last automatic run: \(scheduler.lastStatus)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Email Daily Report", systemImage: "envelope")
            VStack(alignment: .leading, spacing: 12) {
                Text("Sends one day's tracking details as an Excel file, using your Microsoft (Outlook / Microsoft 365) mailbox. Only the Excel file leaves this Mac, straight to Microsoft's mail server.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                field("From (your Microsoft email)") {
                    TextField("you@company.com", text: $from).textFieldStyle(.roundedBorder)
                }
                field("To (comma-separate for several)") {
                    TextField("manager@company.com", text: $to).textFieldStyle(.roundedBorder)
                }
                field("App password") {
                    SecureField("16-character app password", text: $password).textFieldStyle(.roundedBorder)
                }
                Text("Stored in your Mac's Keychain, not in a file. Use an app password, not your normal login password: Microsoft account → Security → Advanced security options → App passwords (needs two-step verification on).")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                Divider()

                scheduleSection

                Divider()

                HStack {
                    DatePicker("Report date", selection: $day, in: ...Date(), displayedComponents: .date)
                        .datePickerStyle(.field)
                    Spacer()
                    Button {
                        send()
                    } label: {
                        if isSending { ProgressView().controlSize(.small) } else { Text("Send Report") }
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSending)
                }
                Text("Pick today or any earlier date. Future dates have no data yet.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)

                if let statusText {
                    Label(statusText, systemImage: statusIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(statusIsError ? .red : .green)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .card()
        }
        .onAppear { password = PasswordStore.load(account: from) ?? "" }
        .onChange(of: password) { _, newValue in
            let account = from.trimmingCharacters(in: .whitespaces)
            if !account.isEmpty { PasswordStore.save(newValue.replacingOccurrences(of: " ", with: ""), account: account) }
        }
    }

    @ViewBuilder
    private func field(_ label: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            content()
        }
    }

    private func fail(_ message: String) {
        statusText = message
        statusIsError = true
    }

    private func send() {
        let sender = from.trimmingCharacters(in: .whitespaces)
        let recipients = EmailSender.recipients(from: to)
        let pass = password.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "")
        statusText = nil

        guard EmailSender.isValidAddress(sender) else { return fail("Enter a valid From email address.") }
        guard !recipients.isEmpty, recipients.allSatisfy(EmailSender.isValidAddress) else { return fail("Enter at least one valid To email address.") }
        guard !pass.isEmpty else { return fail("Enter your app password.") }

        PasswordStore.save(pass, account: sender)
        let reportDay = day
        isSending = true
        statusText = "Building report and sending…"
        statusIsError = false

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result {
                try ReportMailer.sendReport(for: reportDay, from: sender, to: recipients, appPassword: pass, automatic: false)
            }
            DispatchQueue.main.async {
                isSending = false
                switch result {
                case .success(.sent):
                    statusText = "Sent the \(DailyReport.dayString(reportDay)) report to \(recipients.joined(separator: ", "))."
                    statusIsError = false
                case .success(.noData):
                    fail("There is no tracked activity for \(DailyReport.dayString(reportDay)), so nothing was sent.")
                case .failure(let error):
                    fail(error.localizedDescription)
                }
            }
        }
    }
}

private struct PermissionsPane: View {
    @State private var accessibilityGranted = AXIsProcessTrusted()
    @State private var inputMonitoringGranted = CGPreflightListenEventAccess()
    @State private var screenRecordingGranted = CGPreflightScreenCaptureAccess()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "System Permissions", systemImage: "lock.shield")
            VStack(alignment: .leading, spacing: 14) {
                Text("macOS needs your OK before ActivityTracker can see window titles, count activity, or read browser tabs. For each feature you want: click its button, then switch ActivityTracker ON in the list that opens. Quit and reopen the app afterwards.")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)

                PermissionRow(
                    icon: "accessibility",
                    name: "Accessibility",
                    detail: "Window titles for non-browser apps; meeting detection",
                    status: accessibilityGranted ? .granted : .notGranted,
                    actionTitle: "Grant…",
                    action: {
                        WindowTitleTracker.requestAccessibilityPermissionIfNeeded()
                        openPane("Privacy_Accessibility")
                    }
                )
                PermissionRow(
                    icon: "keyboard",
                    name: "Input Monitoring",
                    detail: "Per-minute activity score (counts events only, never what you type)",
                    status: inputMonitoringGranted ? .granted : .notGranted,
                    actionTitle: "Grant…",
                    action: {
                        _ = CGRequestListenEventAccess()
                        openPane("Privacy_ListenEvent")
                    }
                )
                PermissionRow(
                    icon: "safari",
                    name: "Automation (Chrome)",
                    detail: "Browser tab URL & title",
                    status: .unknown(
                        "macOS asks automatically the first time Chrome is in front while tracking. If you clicked Don't Allow, switch ActivityTracker → Google Chrome ON here."
                    ),
                    actionTitle: "Open…",
                    action: { openPane("Privacy_Automation") }
                )
                PermissionRow(
                    icon: "camera",
                    name: "Screen Recording",
                    detail: "Optional periodic screenshots",
                    status: screenRecordingGranted ? .granted : .notGranted,
                    actionTitle: "Grant…",
                    action: {
                        _ = CGRequestScreenCaptureAccess()
                        openPane("Privacy_ScreenCapture")
                    }
                )

                HStack {
                    Button("Open Privacy & Security Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button("Recheck") { recheck() }
                }
                .padding(.top, 4)
            }
            .card()
        }
        .onAppear(perform: recheck)
    }

    private func recheck() {
        accessibilityGranted = AXIsProcessTrusted()
        inputMonitoringGranted = CGPreflightListenEventAccess()
        screenRecordingGranted = CGPreflightScreenCaptureAccess()
    }

    private func openPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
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
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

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
            if let actionTitle, let action {
                Button(actionTitle, action: action)
            }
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
