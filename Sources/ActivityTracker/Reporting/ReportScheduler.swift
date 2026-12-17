import Foundation
import AppKit

/// Sends yesterday's report automatically once a day, at a time the user picks.
/// Runs inside the app (which starts at login). If the Mac was asleep or off at the
/// chosen time, it catches up as soon as the Mac is awake and the app is running.
final class ReportScheduler: ObservableObject {
    static let shared = ReportScheduler()

    private enum Keys {
        static let enabled = "scheduleEnabled"
        static let hour = "scheduleHour"
        static let minute = "scheduleMinute"
        static let lastRunDay = "scheduleLastRunDay"
        static let lastStatus = "scheduleLastStatus"
    }

    private static let maxAttemptsPerDay = 5
    private static let retryInterval: TimeInterval = 15 * 60

    @Published var enabled: Bool {
        didSet { UserDefaults.standard.set(enabled, forKey: Keys.enabled); if enabled { attemptsToday = 0; tick() } }
    }
    @Published var hour: Int {
        didSet { UserDefaults.standard.set(hour, forKey: Keys.hour) }
    }
    @Published var minute: Int {
        didSet { UserDefaults.standard.set(minute, forKey: Keys.minute) }
    }
    @Published private(set) var lastStatus: String

    private var timer: Timer?
    private var running = false
    private var attemptsToday = 0
    private var lastAttempt: Date?

    private init() {
        let d = UserDefaults.standard
        enabled = d.bool(forKey: Keys.enabled)
        hour = d.object(forKey: Keys.hour) as? Int ?? 9
        minute = d.object(forKey: Keys.minute) as? Int ?? 0
        lastStatus = d.string(forKey: Keys.lastStatus) ?? ""
    }

    func start() {
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in self?.tick() }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            // Give the network a moment to come back after waking.
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { self?.tick() }
        }
        tick()
    }

    var scheduledTimeLabel: String {
        let f = DateFormatter()
        f.timeStyle = .short
        var c = DateComponents(); c.hour = hour; c.minute = minute
        return f.string(from: Calendar.current.date(from: c) ?? Date())
    }

    private func setStatus(_ text: String) {
        let f = DateFormatter()
        f.dateStyle = .medium; f.timeStyle = .short
        let full = "\(f.string(from: Date())) — \(text)"
        UserDefaults.standard.set(full, forKey: Keys.lastStatus)
        DispatchQueue.main.async { self.lastStatus = full }
    }

    private func tick() {
        guard enabled, !running else { return }
        let cal = Calendar.current
        let now = Date()
        guard let scheduled = cal.date(bySettingHour: hour, minute: minute, second: 0, of: now), now >= scheduled else { return }

        let todayKey = DailyReport.dayString(now)
        guard UserDefaults.standard.string(forKey: Keys.lastRunDay) != todayKey else { return }
        if let last = lastAttempt, now.timeIntervalSince(last) < Self.retryInterval { return }

        let d = UserDefaults.standard
        let from = (d.string(forKey: "emailReportFrom") ?? "").trimmingCharacters(in: .whitespaces)
        let to = EmailSender.recipients(from: d.string(forKey: "emailReportTo") ?? "")
        guard EmailSender.isValidAddress(from), !to.isEmpty, to.allSatisfy(EmailSender.isValidAddress),
              let password = PasswordStore.load(account: from), !password.isEmpty else {
            setStatus("Not sent — fill in From, To and App password above.")
            return
        }

        guard let yesterday = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)) else { return }
        running = true
        lastAttempt = now
        attemptsToday += 1
        let attempt = attemptsToday

        DispatchQueue.global(qos: .utility).async {
            let result = Result { try ReportMailer.sendReport(for: yesterday, from: from, to: to, appPassword: password, automatic: true) }
            DispatchQueue.main.async {
                self.running = false
                let label = DailyReport.dayString(yesterday)
                switch result {
                case .success(.sent):
                    UserDefaults.standard.set(todayKey, forKey: Keys.lastRunDay)
                    self.attemptsToday = 0
                    self.setStatus("Sent the \(label) report to \(to.joined(separator: ", ")).")
                case .success(.noData):
                    UserDefaults.standard.set(todayKey, forKey: Keys.lastRunDay)
                    self.attemptsToday = 0
                    self.setStatus("Nothing sent — no tracked activity on \(label).")
                case .failure(let error):
                    if attempt >= Self.maxAttemptsPerDay {
                        UserDefaults.standard.set(todayKey, forKey: Keys.lastRunDay)
                        self.attemptsToday = 0
                        self.setStatus("Failed after \(attempt) tries: \(error.localizedDescription)")
                    } else {
                        self.setStatus("Could not send (\(error.localizedDescription)) Will retry in 15 minutes.")
                    }
                }
            }
        }
    }
}
