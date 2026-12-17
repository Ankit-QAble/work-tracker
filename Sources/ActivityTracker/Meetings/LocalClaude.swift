import Foundation

/// Uses the Claude command-line tool already signed in on this Mac (your Claude plan),
/// as an alternative to an API key.
enum LocalClaude {
    /// Where a `claude` executable might live, newest Claude-app copy first.
    static func find() -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates = [
            "\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "\(home)/.npm-global/bin/claude",
            "\(home)/.bun/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude",
        ]
        let bundled = "\(home)/Library/Application Support/Claude/claude-code"
        if let versions = try? fm.contentsOfDirectory(atPath: bundled) {
            for v in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
                if let hashes = try? fm.contentsOfDirectory(atPath: "\(bundled)/\(v)") {
                    for h in hashes { candidates.append("\(bundled)/\(v)/\(h)/claude.app/Contents/MacOS/claude") }
                }
            }
        }
        return candidates.first { fm.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    static let notSignedInMessage = "Local Claude isn't signed in. Open Terminal and run:  claude  (then type /login and sign in with your Claude account). Or use “Copy prompt” below and paste it into the Claude app."

    /// Runs one prompt through the CLI and returns the text answer.
    static func run(system: String, prompt: String) async throws -> String {
        guard let exe = find() else {
            throw ClaudeClient.ClaudeError(message: "Claude isn't installed as a command-line tool on this Mac. Use an API key, or “Copy prompt” and paste it into the Claude app.")
        }
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = exe
                // `--tools ""` turns off every built-in tool. This call only summarises text, and the
                // transcript contains whatever the other participants said — untrusted input that
                // the full Claude Code agent (file access, shell) has no business acting on.
                proc.arguments = ["-p", "--output-format", "text", "--no-session-persistence",
                                  "--tools", "", "--system-prompt", system]
                proc.currentDirectoryURL = FileManager.default.temporaryDirectory
                let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
                proc.standardInput = stdin
                proc.standardOutput = stdout
                proc.standardError = stderr
                do { try proc.run() } catch {
                    return cont.resume(throwing: ClaudeClient.ClaudeError(message: "Could not start Claude: \(error.localizedDescription)"))
                }
                let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
                DispatchQueue.global().asyncAfter(deadline: .now() + 600, execute: killer)

                stdin.fileHandleForWriting.write(Data(prompt.utf8))
                stdin.fileHandleForWriting.closeFile()
                let out = stdout.fileHandleForReading.readDataToEndOfFile()
                let err = stderr.fileHandleForReading.readDataToEndOfFile()
                proc.waitUntilExit()
                killer.cancel()

                let text = (String(data: out, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let errText = (String(data: err, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                cont.resume(with: Result { try interpret(text: text, errText: errText, status: proc.terminationStatus) })
            }
        }
    }

    /// Turns the CLI's raw result into the minutes text or a user-facing error.
    ///
    /// The "not signed in" phrases are only trusted when the run failed or produced a short
    /// notice. A real set of minutes is long, and can legitimately contain "/login" or
    /// "not logged in" (e.g. a meeting about a login page) — those must never be mistaken
    /// for the CLI asking the user to sign in.
    static func interpret(text: String, errText: String, status: Int32) throws -> String {
        let failed = status != 0 || text.isEmpty
        if failed || text.count < 300,
           signalsSignedOut(text) || signalsSignedOut(errText) {
            throw ClaudeClient.ClaudeError(message: notSignedInMessage)
        }
        guard !failed else {
            let detail = errText.isEmpty ? "exit code \(status)" : String(errText.prefix(300))
            throw ClaudeClient.ClaudeError(message: "Local Claude failed: \(detail)")
        }
        return text
    }

    private static func signalsSignedOut(_ s: String) -> Bool {
        s.localizedCaseInsensitiveContains("not logged in") || s.localizedCaseInsensitiveContains("/login")
    }
}
