import Foundation

/// Builds a day's report and emails it. Used by both the Send button and the scheduler.
enum ReportMailer {
    enum Outcome { case sent, noData }

    static func sendReport(for day: Date, from: String, to: [String], appPassword: String, automatic: Bool) throws -> Outcome {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(DailyReport.fileName(for: day))
        defer { try? FileManager.default.removeItem(at: file) }
        let summary: DailyReport.Summary
        do {
            summary = try DailyReport.build(for: day, to: file)
        } catch DailyReport.ReportError.noData {
            return .noData
        }
        let message = ReportComposer.compose(summary, automatic: automatic, attachmentName: file.lastPathComponent)
        try EmailSender.send(from: from, to: to, appPassword: appPassword, subject: message.subject,
                             plainBody: message.plain, htmlBody: message.html, attachment: file)
        return .sent
    }
}
