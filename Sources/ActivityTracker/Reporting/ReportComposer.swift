import Foundation

/// Writes the wording of the report email (plain-text + HTML versions).
enum ReportComposer {
    struct Message {
        let subject: String
        let plain: String
        let html: String
    }

    static func compose(_ s: DailyReport.Summary, automatic: Bool, attachmentName: String) -> Message {
        let machine = Host.current().localizedName ?? "this Mac"
        let sentLine = automatic
            ? "This report was sent automatically by ActivityTracker on \(machine)."
            : "This report was sent from ActivityTracker on \(machine)."

        func hm(_ seconds: Double) -> String {
            let total = Int(seconds.rounded())
            let h = total / 3600, m = (total % 3600) / 60
            if h == 0 { return "\(m) min" }
            return m == 0 ? "\(h) h" : "\(h) h \(m) min"
        }

        let window: String = {
            guard let first = s.firstActive, let last = s.lastActive else { return "—" }
            return "\(first) – \(last)"
        }()

        var stats: [(String, String)] = [
            ("Active time", hm(s.activeSeconds)),
            ("Meetings", hm(s.meetingSeconds)),
            ("Idle time", hm(s.idleSeconds)),
            ("Working window", window),
        ]
        if let score = s.averageScore { stats.append(("Average activity score", "\(score) / 100")) }

        // Plain text
        var plain = "Hello,\n\nPlease find attached the daily activity report for \(s.dayLabel).\n\nAT A GLANCE\n"
        for (k, v) in stats { plain += "  \(k): \(v)\n" }
        if !s.topApps.isEmpty {
            plain += "\nMOST USED APPS\n"
            for (i, a) in s.topApps.enumerated() { plain += "  \(i + 1). \(a.name) — \(hm(a.seconds))\n" }
        }
        if !s.topSites.isEmpty {
            plain += "\nMOST VISITED WEBSITES\n"
            for (i, a) in s.topSites.enumerated() { plain += "  \(i + 1). \(a.name) — \(hm(a.seconds))\n" }
        }
        plain += "\nThe attached Excel file (\(attachmentName)) has the full breakdown: Summary, Apps, Websites, a minute-by-minute Timeline, and Meetings.\n\nKind regards,\nActivityTracker\n\n--\n\(sentLine)\n"

        // HTML
        func e(_ t: String) -> String {
            t.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
        }
        func list(_ title: String, _ items: [(name: String, seconds: Double)]) -> String {
            guard !items.isEmpty else { return "" }
            var h = "<h3 style=\"margin:22px 0 8px;font-size:14px;color:#2F5D8A;\">\(title)</h3><table style=\"border-collapse:collapse;width:100%;font-size:14px;\">"
            for (i, a) in items.enumerated() {
                h += "<tr><td style=\"padding:6px 0;border-bottom:1px solid #eee;\">\(i + 1). \(e(a.name))</td><td style=\"padding:6px 0;border-bottom:1px solid #eee;text-align:right;color:#555;\">\(hm(a.seconds))</td></tr>"
            }
            return h + "</table>"
        }
        var statCells = ""
        for (k, v) in stats {
            statCells += "<tr><td style=\"padding:8px 12px;color:#666;\">\(e(k))</td><td style=\"padding:8px 12px;text-align:right;font-weight:600;\">\(e(v))</td></tr>"
        }
        let html = """
        <!DOCTYPE html><html><body style="margin:0;padding:0;background:#f4f6f8;">
        <div style="max-width:600px;margin:0 auto;padding:24px;font-family:-apple-system,'Segoe UI',Helvetica,Arial,sans-serif;color:#222;">
          <div style="background:#2F5D8A;color:#fff;padding:20px 24px;border-radius:10px 10px 0 0;">
            <div style="font-size:12px;letter-spacing:1px;text-transform:uppercase;opacity:.8;">Daily Activity Report</div>
            <div style="font-size:20px;font-weight:600;margin-top:4px;">\(e(s.dayLabel))</div>
          </div>
          <div style="background:#fff;padding:24px;border-radius:0 0 10px 10px;">
            <p style="margin:0 0 16px;font-size:14px;line-height:1.5;">Hello,<br><br>Please find attached the daily activity report for <b>\(e(s.dayLabel))</b>. Here is how the day looked:</p>
            <table style="border-collapse:collapse;width:100%;background:#f4f6f8;border-radius:8px;font-size:14px;">\(statCells)</table>
            \(list("Most used apps", s.topApps))
            \(list("Most visited websites", s.topSites))
            <p style="margin:24px 0 0;font-size:13px;line-height:1.5;color:#555;">The attached Excel file (<b>\(e(attachmentName))</b>) has the full breakdown: Summary, Apps, Websites, a detailed Timeline, and Meetings.</p>
            <p style="margin:20px 0 0;font-size:14px;">Kind regards,<br>ActivityTracker</p>
          </div>
          <p style="text-align:center;font-size:11px;color:#999;margin:14px 0 0;">\(e(sentLine))</p>
        </div></body></html>
        """

        return Message(subject: "Daily Activity Report – \(s.dayLabel)", plain: plain, html: html)
    }
}
