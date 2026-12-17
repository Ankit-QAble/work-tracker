import Foundation

/// Builds the one-day Excel report from the local database.
enum DailyReport {
    enum ReportError: Error, LocalizedError {
        case noData
        var errorDescription: String? { "There is no tracked activity for that date." }
    }

    /// Headline numbers for the day, used to write the email body.
    struct Summary {
        var date: Date
        var dayLabel: String
        var activeSeconds: Double
        var meetingSeconds: Double
        var idleSeconds: Double
        var pausedSeconds: Double
        var firstActive: String?
        var lastActive: String?
        var averageScore: Int?
        var topApps: [(name: String, seconds: Double)]
        var topSites: [(name: String, seconds: Double)]
    }

    static func fileName(for day: Date) -> String {
        "ActivityTracker_\(dayString(day)).xlsx"
    }

    static func dayString(_ day: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: day)
    }

    /// Writes the report for `day` to `url`. Safe to call off the main thread.
    @discardableResult
    static func build(for day: Date, to url: URL, calendar: Calendar = .current) throws -> Summary {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start)!
        let now = Date()

        let timeFmt = DateFormatter()
        timeFmt.dateFormat = "HH:mm:ss"

        struct Row { let start: Date; let end: Date; let app: String; let title: String; let domain: String; let url: String; let type: String }
        var rows: [Row] = []
        for i in ActivityStore.shared.intervals(from: start, to: end) {
            let s = max(i.startTime, start)
            let e = min(i.endTime ?? now, end)
            guard e > s else { continue }
            let type = i.isIdle ? (i.appName == "Paused" ? "Paused" : "Idle") : "Active"
            rows.append(Row(start: s, end: e, app: i.appName, title: i.windowTitle ?? "", domain: i.domain ?? "", url: i.url ?? "", type: type))
        }
        rows.sort { $0.start < $1.start }

        var meetings: [(start: Date, end: Date, app: String)] = []
        for m in ActivityStore.shared.meetingSessions(from: start, to: end) {
            let s = max(m.startTime, start)
            let e = min(m.endTime ?? now, end)
            if e > s { meetings.append((s, e, m.appName)) }
        }

        guard !rows.isEmpty || !meetings.isEmpty else { throw ReportError.noData }

        func seconds(_ type: String) -> Double {
            rows.filter { $0.type == type }.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        }
        func minutes(_ s: Double) -> Double { (s / 60 * 10).rounded() / 10 }

        let activeSeconds = seconds("Active")
        let idleSeconds = seconds("Idle")
        let pausedSeconds = seconds("Paused")
        let meetingSeconds = meetings.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
        let avgScore = ActivityStore.shared.averageActivityScore(from: start, to: end)
        let firstActive = rows.first { $0.type == "Active" }?.start
        let lastActive = rows.last { $0.type == "Active" }?.end

        let dayLabel: String = {
            let f = DateFormatter()
            f.dateFormat = "EEEE, d MMMM yyyy"
            return f.string(from: start)
        }()

        func hm(_ seconds: Double) -> String {
            let total = Int(seconds.rounded())
            return "\(total / 3600)h \((total % 3600) / 60)m"
        }

        let summary = XLSXSheet(name: "Summary", rows: [
            [.header("ActivityTracker report"), .header(dayLabel)],
            [.text("Tracked (active) time"), .text(hm(activeSeconds))],
            [.text("Meeting time"), .text(hm(meetingSeconds))],
            [.text("Idle time"), .text(hm(idleSeconds))],
            [.text("Paused time"), .text(hm(pausedSeconds))],
            [.text("First activity"), .text(firstActive.map(timeFmt.string) ?? "—")],
            [.text("Last activity"), .text(lastActive.map(timeFmt.string) ?? "—")],
            [.text("Average activity score (0-100)"), avgScore.map { .number(Double($0)) } ?? .text("—")],
        ], columnWidths: [34, 30])

        // Apps: active time per app.
        var appTotals: [String: (seconds: Double, visits: Int)] = [:]
        var domainTotals: [String: Double] = [:]
        for r in rows where r.type == "Active" {
            let d = r.end.timeIntervalSince(r.start)
            appTotals[r.app, default: (0, 0)].seconds += d
            appTotals[r.app, default: (0, 0)].visits += 1
            if !r.domain.isEmpty { domainTotals[r.domain, default: 0] += d }
        }
        var appRows: [[XLSXSheet.Cell]] = [[.header("App"), .header("Time (min)"), .header("Time (h:mm)"), .header("Visits")]]
        for (app, v) in appTotals.sorted(by: { $0.value.seconds > $1.value.seconds }) {
            appRows.append([.text(app), .number(minutes(v.seconds)), .text(hm(v.seconds)), .number(Double(v.visits))])
        }
        let apps = XLSXSheet(name: "Apps", rows: appRows, columnWidths: [36, 14, 14, 10])

        var domainRows: [[XLSXSheet.Cell]] = [[.header("Website"), .header("Time (min)"), .header("Time (h:mm)")]]
        for (domain, secs) in domainTotals.sorted(by: { $0.value > $1.value }) {
            domainRows.append([.text(domain), .number(minutes(secs)), .text(hm(secs))])
        }
        let websites = XLSXSheet(name: "Websites", rows: domainRows, columnWidths: [40, 14, 14])

        var timelineRows: [[XLSXSheet.Cell]] = [[.header("Start"), .header("End"), .header("Duration (min)"), .header("Type"), .header("App"), .header("Window title"), .header("Website"), .header("URL")]]
        for r in rows {
            timelineRows.append([
                .text(timeFmt.string(from: r.start)), .text(timeFmt.string(from: r.end)),
                .number(minutes(r.end.timeIntervalSince(r.start))),
                .text(r.type), .text(r.app), .text(r.title), .text(r.domain), .text(r.url),
            ])
        }
        let timeline = XLSXSheet(name: "Timeline", rows: timelineRows, columnWidths: [10, 10, 15, 9, 24, 50, 28, 50])

        var meetingRows: [[XLSXSheet.Cell]] = [[.header("App"), .header("Start"), .header("End"), .header("Duration (min)")]]
        for m in meetings.sorted(by: { $0.start < $1.start }) {
            meetingRows.append([.text(m.app), .text(timeFmt.string(from: m.start)), .text(timeFmt.string(from: m.end)), .number(minutes(m.end.timeIntervalSince(m.start)))])
        }
        let meetingSheet = XLSXSheet(name: "Meetings", rows: meetingRows, columnWidths: [24, 10, 10, 15])

        try XLSXWriter.write(sheets: [summary, apps, websites, timeline, meetingSheet], to: url)

        return Summary(
            date: start, dayLabel: dayLabel,
            activeSeconds: activeSeconds, meetingSeconds: meetingSeconds,
            idleSeconds: idleSeconds, pausedSeconds: pausedSeconds,
            firstActive: firstActive.map(timeFmt.string), lastActive: lastActive.map(timeFmt.string),
            averageScore: avgScore,
            topApps: appTotals.sorted { $0.value.seconds > $1.value.seconds }.prefix(5).map { ($0.key, $0.value.seconds) },
            topSites: domainTotals.sorted { $0.value > $1.value }.prefix(5).map { ($0.key, $0.value) }
        )
    }
}
