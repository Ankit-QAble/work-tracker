import SwiftUI
import AppKit
import ApplicationServices
import CoreGraphics

enum SettingsRouter { static var openMeetings = false }

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general = "General"
    case screenshots = "Screenshots"
    case email = "Email Report"
    case meetings = "Meeting Notes"
    case excludedApps = "Excluded Apps"
    case permissions = "Permissions"

    var id: String { rawValue }

    var systemImage: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .screenshots: return "camera.viewfinder"
        case .email: return "envelope"
        case .meetings: return "waveform.and.mic"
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
                    case .meetings: MeetingNotesPane()
                    case .excludedApps: ExcludedAppsPane()
                    case .permissions: PermissionsPane()
                    }
                }
                .padding(DS.spacingLarge)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(selection?.rawValue ?? "Settings")
        }
        .onReceive(NotificationCenter.default.publisher(for: .showMeetingNotes)) { _ in selection = .meetings }
        .onAppear { if SettingsRouter.openMeetings { SettingsRouter.openMeetings = false; selection = .meetings } }
        .frame(width: 620, height: 580)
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

private struct MeetingNotesPane: View {
    @ObservedObject private var notes = MeetingNotes.shared
    @AppStorage("meetingUserName") private var userName: String = ""
    @AppStorage("meetingContext") private var context: String = ""
    @AppStorage("meetingKeepAudio") private var keepAudio: Bool = true
    @State private var apiKey: String = ""
    @State private var selectedID: String?
    @State private var now = Date()
    @State private var emailStatus: String?
    @State private var emailIsError = false
    @State private var emailing = false
    @State private var testing = false
    @State private var testResult: String?
    @State private var testOK = false
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var selected: MeetingRecord? { notes.meetings.first { $0.id == selectedID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeader(title: "Record a Meeting", systemImage: "waveform.and.mic")
            VStack(alignment: .leading, spacing: 10) {
                Text("Records your microphone and the meeting's audio (Teams, Meet, Zoom — anything playing on this Mac), transcribes it on this Mac, and asks Claude to write the Minutes of Meeting. You can also start and stop from the menu bar.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    switch notes.state {
                    case .idle:
                        Button { notes.start() } label: { Label("Start Recording", systemImage: "record.circle") }
                            .buttonStyle(.borderedProminent).tint(.red)
                    case .recording(let since):
                        Button { notes.stop() } label: { Label("Stop & Create Minutes", systemImage: "stop.circle.fill") }
                            .buttonStyle(.borderedProminent)
                        Text("● REC  \(elapsed(since))").font(.system(size: 12, weight: .semibold)).foregroundStyle(.red).monospacedDigit()
                    case .processing(let step):
                        ProgressView().controlSize(.small)
                        Text(step).font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                }
                if case .recording = notes.state {
                    VStack(alignment: .leading, spacing: 4) {
                        levelBar("Meeting audio (others)", notes.systemLevel)
                        levelBar("Your microphone", notes.micLevel)
                        Text("If both bars stay flat while people are talking, nothing is being captured.")
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                }
                if !notes.message.isEmpty {
                    Label(notes.message, systemImage: notes.messageIsError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(notes.messageIsError ? .orange : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if notes.showKeyboardSettingsHint {
                    Button("Open Keyboard Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Keyboard-Settings.extension") { NSWorkspace.shared.open(url) }
                    }
                }
            }
            .card()

            SectionHeader(title: "Setup", systemImage: "key")
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("How Claude writes the minutes").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    if let exe = LocalClaude.find() {
                        Label("Claude found on this Mac — used automatically if no API key is entered.", systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11)).foregroundStyle(.green)
                        Text(exe.path).font(.system(size: 10)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
                        HStack {
                            Button(testing ? "Testing…" : "Test connection") { testLocalClaude() }.disabled(testing)
                            if let testResult { Text(testResult).font(.system(size: 11)).foregroundStyle(testOK ? .green : .orange).fixedSize(horizontal: false, vertical: true) }
                        }
                    } else {
                        Label("Claude command-line tool not found on this Mac.", systemImage: "info.circle")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Text("No API key? You can still get minutes: open a meeting below, press “Copy prompt”, and paste it into a new chat in the Claude app (uses your paid plan).")
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                    Text("Optional — Claude API key").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary).padding(.top, 4)
                    SecureField("sk-ant-…  (leave empty to use your Claude plan)", text: $apiKey).textFieldStyle(.roundedBorder)
                    Text("From console.anthropic.com. Stored in your Mac's Keychain. Only transcript text is sent to Claude — never audio.")
                        .font(.system(size: 11)).foregroundStyle(.tertiary)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Your name (used in the transcript)").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    TextField("e.g. Ankit", text: $userName).textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Extra context for Claude (optional)").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    TextField("e.g. Weekly sync with Priya, Rahul and Meera on Project X", text: $context).textFieldStyle(.roundedBorder)
                }
                Toggle("Keep the full audio recording of each meeting", isOn: $keepAudio).toggleStyle(.switch)
                Text("When a meeting ends, a folder opens with the full audio (meeting-audio.m4a), the transcript and the minutes. Turn this off to delete the audio once it has been turned into text. First use asks for Microphone and Speech Recognition access; system audio needs Screen & System Audio Recording (the same permission as screenshots).")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .card()

            SectionHeader(title: "Past Meetings", systemImage: "clock.arrow.circlepath")
            VStack(alignment: .leading, spacing: 10) {
                if notes.meetings.isEmpty {
                    Text("No meetings recorded yet.").font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    Picker("Meeting", selection: $selectedID) {
                        Text("Select…").tag(String?.none)
                        ForEach(notes.meetings) { m in
                            Text("\(m.date.formatted(date: .abbreviated, time: .shortened)) · \(m.durationMinutes) min").tag(String?.some(m.id))
                        }
                    }
                    if let m = selected { detail(m) }
                }
            }
            .card()
        }
        .onAppear {
            apiKey = PasswordStore.load(account: MeetingNotes.keyAccount, service: MeetingNotes.keyService) ?? ""
            notes.reload()
            if selectedID == nil { selectedID = notes.meetings.first?.id }
        }
        .onChange(of: apiKey) { _, v in
            PasswordStore.save(v.trimmingCharacters(in: .whitespaces), account: MeetingNotes.keyAccount, service: MeetingNotes.keyService)
        }
        .onChange(of: notes.meetings) { _, list in if selectedID == nil || !list.contains(where: { $0.id == selectedID }) { selectedID = list.first?.id } }
        .onReceive(clock) { now = $0 }
    }

    private func levelBar(_ label: String, _ level: Float) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 11)).frame(width: 150, alignment: .leading)
            ProgressView(value: Double(min(1, level * 3)))
        }
    }

    private func testLocalClaude() {
        testing = true; testResult = nil
        Task {
            do {
                let reply = try await LocalClaude.run(system: "Reply with the single word OK.", prompt: "Say OK.")
                await MainActor.run { testOK = true; testResult = "Works — Claude replied “\(reply.prefix(20))”."; testing = false }
            } catch {
                await MainActor.run { testOK = false; testResult = error.localizedDescription; testing = false }
            }
        }
    }

    private func elapsed(_ since: Date) -> String {
        let t = max(0, Int(now.timeIntervalSince(since)))
        return String(format: "%02d:%02d:%02d", t / 3600, (t % 3600) / 60, t % 60)
    }

    @ViewBuilder
    private func detail(_ m: MeetingRecord) -> some View {
        if m.hasMinutes, let text = try? String(contentsOf: m.minutesURL, encoding: .utf8) {
            ScrollView { MarkdownView(markdown: text).padding(10) }
                .frame(height: 240)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
        } else if m.hasTranscript {
            Text("Transcript saved, but there are no minutes yet.").font(.system(size: 12)).foregroundStyle(.secondary)
        } else {
            Text("Nothing was saved for this meeting.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        HStack {
            if m.hasTranscript {
                Button(m.hasMinutes ? "Regenerate minutes" : "Generate minutes") { notes.regenerateMinutes(for: m) }
                    .disabled(notes.state != .idle)
            }
            if m.hasTranscript {
                Button("Copy prompt") {
                    if let t = notes.promptText(for: m) { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string) }
                }
                .help("Copies the instructions + transcript. Paste into a new chat in the Claude app.")
                Button("Open Claude") { NSWorkspace.shared.launchApplication("Claude") }
            }
            if m.hasFullAudio {
                Button("Play audio") { NSWorkspace.shared.open(m.audioURL) }
            }
            if !m.hasTranscript && m.hasAudio {
                Button("Transcribe again") { notes.retranscribe(m) }.disabled(notes.state != .idle)
            }
            if m.hasMinutes {
                Button("Copy") {
                    if let t = try? String(contentsOf: m.minutesURL, encoding: .utf8) {
                        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(t, forType: .string)
                    }
                }
                Button { emailMinutes(m) } label: { if emailing { ProgressView().controlSize(.small) } else { Text("Email minutes") } }
                    .disabled(emailing)
            }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([m.folder]) }
            Spacer()
            Button("Delete", role: .destructive) { notes.delete(m) }
        }
        if let emailStatus {
            Label(emailStatus, systemImage: emailIsError ? "xmark.octagon.fill" : "checkmark.circle.fill")
                .font(.system(size: 12)).foregroundStyle(emailIsError ? .red : .green)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func emailMinutes(_ m: MeetingRecord) {
        let d = UserDefaults.standard
        let from = (d.string(forKey: "emailReportFrom") ?? "").trimmingCharacters(in: .whitespaces)
        let to = EmailSender.recipients(from: d.string(forKey: "emailReportTo") ?? "")
        guard EmailSender.isValidAddress(from), !to.isEmpty, to.allSatisfy(EmailSender.isValidAddress),
              let pass = PasswordStore.load(account: from), !pass.isEmpty,
              let md = try? String(contentsOf: m.minutesURL, encoding: .utf8) else {
            emailIsError = true
            emailStatus = "Fill in From, To and App password under Settings → Email Report first."
            return
        }
        emailing = true; emailStatus = nil
        let when = m.date.formatted(date: .complete, time: .shortened)
        DispatchQueue.global(qos: .userInitiated).async {
            let html = """
            <!DOCTYPE html><html><body style="margin:0;background:#f4f6f8;"><div style="max-width:640px;margin:0 auto;padding:24px;font-family:-apple-system,'Segoe UI',Helvetica,Arial,sans-serif;color:#222;font-size:14px;line-height:1.5;"><div style="background:#fff;padding:24px;border-radius:10px;">\(MarkdownBlock.html(md))</div><p style="text-align:center;font-size:11px;color:#999;">Generated by ActivityTracker from the meeting on \(when). The full transcript is attached.</p></div></body></html>
            """
            let result = Result {
                try EmailSender.send(from: from, to: to, appPassword: pass, subject: "Minutes of Meeting – \(when)",
                                     plainBody: md + "\n\n--\nGenerated by ActivityTracker. The full transcript is attached.",
                                     htmlBody: html, attachment: m.transcriptURL)
            }
            DispatchQueue.main.async {
                emailing = false
                switch result {
                case .success: emailIsError = false; emailStatus = "Sent the minutes to \(to.joined(separator: ", "))."
                case .failure(let e): emailIsError = true; emailStatus = e.localizedDescription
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
