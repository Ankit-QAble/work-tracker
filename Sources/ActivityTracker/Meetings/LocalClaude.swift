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
                proc.arguments = ["-p", "--output-format", "text", "--no-session-persistence", "--system-prompt", system]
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
                if text.localizedCaseInsensitiveContains("not logged in") || errText.localizedCaseInsensitiveContains("not logged in")
                    || text.localizedCaseInsensitiveContains("/login") {
                    return cont.resume(throwing: ClaudeClient.ClaudeError(message: notSignedInMessage))
                }
                guard proc.terminationStatus == 0, !text.isEmpty else {
                    let detail = errText.isEmpty ? "exit code \(proc.terminationStatus)" : String(errText.prefix(300))
                    return cont.resume(throwing: ClaudeClient.ClaudeError(message: "Local Claude failed: \(detail)"))
                }
                cont.resume(returning: text)
            }
        }
    }
}
