import Foundation
import Security

/// Stores the SMTP app password in the user's login Keychain (never in UserDefaults).
enum PasswordStore {
    private static let defaultService = "com.ankit.activitytracker.smtp"

    static func load(account: String, service: String = defaultService) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func save(_ password: String, account: String, service: String = defaultService) {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(base as CFDictionary)
        guard !password.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(password.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// Sends mail through Microsoft's SMTP service (Outlook / Microsoft 365) using the
/// system `curl`, which speaks SMTP with STARTTLS. The password is handed to curl
/// on stdin, so it never appears in the process list or on disk.
enum EmailSender {
    struct SendError: Error, LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func smtpHost(forSender from: String) -> String {
        let domain = from.split(separator: "@").last.map { $0.lowercased() } ?? ""
        let personal = ["outlook.com", "hotmail.com", "live.com", "msn.com"]
        return personal.contains(domain) || domain.hasPrefix("outlook.") || domain.hasPrefix("hotmail.")
            ? "smtp-mail.outlook.com" : "smtp.office365.com"
    }

    static func recipients(from raw: String) -> [String] {
        raw.split(whereSeparator: { ",; \n".contains($0) })
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    static func isValidAddress(_ s: String) -> Bool {
        s.range(of: #"^[^\s@]+@[^\s@]+\.[^\s@]+$"#, options: .regularExpression) != nil
    }

    /// RFC 2047 encoding so subjects can safely contain accents and dashes.
    static func encodedSubject(_ s: String) -> String {
        "=?UTF-8?B?\(Data(s.utf8).base64EncodedString())?="
    }

    private static func wrapBase64(_ data: Data) -> String {
        data.base64EncodedString(options: [.lineLength76Characters, .endLineWithCarriageReturn, .endLineWithLineFeed])
    }

    static func buildMIME(from: String, to: [String], subject: String, plainBody: String, htmlBody: String, attachment: URL) throws -> String {
        let mixed = "ActivityTracker-mixed-\(UUID().uuidString)"
        let alt = "ActivityTracker-alt-\(UUID().uuidString)"
        let data = try Data(contentsOf: attachment)

        let dateFmt = DateFormatter()
        dateFmt.locale = Locale(identifier: "en_US_POSIX")
        dateFmt.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"

        var mime = ""
        mime += "From: \(from)\r\n"
        mime += "To: \(to.joined(separator: ", "))\r\n"
        mime += "Subject: \(encodedSubject(subject))\r\n"
        mime += "Date: \(dateFmt.string(from: Date()))\r\n"
        mime += "MIME-Version: 1.0\r\n"
        mime += "Content-Type: multipart/mixed; boundary=\"\(mixed)\"\r\n\r\n"

        mime += "--\(mixed)\r\nContent-Type: multipart/alternative; boundary=\"\(alt)\"\r\n\r\n"
        mime += "--\(alt)\r\nContent-Type: text/plain; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(wrapBase64(Data(plainBody.utf8)))\r\n"
        mime += "--\(alt)\r\nContent-Type: text/html; charset=UTF-8\r\nContent-Transfer-Encoding: base64\r\n\r\n\(wrapBase64(Data(htmlBody.utf8)))\r\n"
        mime += "--\(alt)--\r\n\r\n"

        mime += "--\(mixed)\r\n"
        let contentType = attachment.pathExtension.lowercased() == "txt"
            ? "text/plain; charset=UTF-8"
            : "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
        mime += "Content-Type: \(contentType); name=\"\(attachment.lastPathComponent)\"\r\n"
        mime += "Content-Transfer-Encoding: base64\r\n"
        mime += "Content-Disposition: attachment; filename=\"\(attachment.lastPathComponent)\"\r\n\r\n"
        mime += wrapBase64(data) + "\r\n--\(mixed)--\r\n"
        return mime
    }

    static func send(from: String, to: [String], appPassword: String, subject: String,
                     plainBody: String, htmlBody: String, attachment: URL) throws {
        let mime = try buildMIME(from: from, to: to, subject: subject, plainBody: plainBody, htmlBody: htmlBody, attachment: attachment)

        let mimeFile = FileManager.default.temporaryDirectory.appendingPathComponent("mail-\(UUID().uuidString).eml")
        try mime.write(to: mimeFile, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: mimeFile) }

        var args = ["--silent", "--show-error", "--ssl-reqd", "--connect-timeout", "20", "--max-time", "90",
                    "--url", "smtp://\(smtpHost(forSender: from)):587",
                    "--mail-from", from]
        for r in to { args += ["--mail-rcpt", r] }
        args += ["--upload-file", mimeFile.path, "--config", "-"]

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
        proc.arguments = args
        let stdin = Pipe(), stderr = Pipe()
        proc.standardInput = stdin
        proc.standardError = stderr
        proc.standardOutput = Pipe()
        try proc.run()

        func q(_ s: String) -> String { s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") }
        stdin.fileHandleForWriting.write(Data("user = \"\(q(from)):\(q(appPassword))\"\n".utf8))
        stdin.fileHandleForWriting.closeFile()
        proc.waitUntilExit()

        guard proc.terminationStatus != 0 else { return }
        let detail = String(data: stderr.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        switch proc.terminationStatus {
        case 67:
            throw SendError(message: "Sign-in was rejected. Check the email address and app password. If they are right, your organisation may have turned off SMTP sign-in (ask your IT admin to enable \"Authenticated SMTP\" for this mailbox).")
        case 6, 7, 28:
            throw SendError(message: "Could not reach Microsoft's mail server. Check your internet connection and try again.")
        case 55, 56, 25:
            throw SendError(message: "The mail server refused the message. \(detail)")
        default:
            throw SendError(message: detail.isEmpty ? "Sending failed (error \(proc.terminationStatus))." : detail)
        }
    }
}
