import Foundation

/// Minimal Anthropic Messages API client, used to turn a transcript into minutes.
enum ClaudeClient {
    struct ClaudeError: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static let model = "claude-sonnet-5-5"

    static func prompts(transcript: String, meetingDate: String, durationMinutes: Int,
                        userName: String, context: String) -> (system: String, user: String) {
        let system = """
        You are an expert executive assistant who writes clear, accurate Minutes of Meeting (MOM) from automatic transcripts.
        Rules:
        - Use only what is in the transcript. Never invent names, dates, owners or decisions. If something is not stated, write "Not stated".
        - The transcript is machine-generated and may contain recognition errors; correct obvious ones using context.
        - Speaker labels: lines labelled with the user's name (or "You") come from the user's microphone. Lines labelled "Others" are all remote participants mixed together — they are not separated. Work out who is speaking from how people address each other; if unsure, say "a participant".
        - Be concise and professional. Use plain bullet lists; do not use tables.
        """
        let attendeesHint = userName.isEmpty ? "" : "The person who recorded this meeting is \(userName).\n"
        let contextHint = context.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "Extra context from the user: \(context)\n"
        let prompt = """
        Meeting date: \(meetingDate)
        Approximate duration: \(durationMinutes) minutes
        \(attendeesHint)\(contextHint)
        Write the Minutes of Meeting in Markdown with exactly these sections:

        # Minutes of Meeting
        **Title:** (a short descriptive title)
        **Date:** …  **Duration:** …
        **Attendees:** (names you can identify from the transcript)

        ## Summary
        (3–5 sentences)

        ## Key Discussion Points
        (bullets, grouped by topic)

        ## Decisions
        (bullets, or "None recorded")

        ## Action Items
        (bullets in the form: **Owner** — task — due date if stated)

        ## Open Questions & Risks
        (bullets, or "None")

        Transcript:
        \(transcript)
        """

        return (system, prompt)
    }

    static func generateMinutes(transcript: String, meetingDate: String, durationMinutes: Int,
                                userName: String, context: String, apiKey: String) async throws -> String {
        let (system, prompt) = prompts(transcript: transcript, meetingDate: meetingDate, durationMinutes: durationMinutes,
                                       userName: userName, context: context)
        var request = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 300
        request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        let body: [String: Any] = [
            "model": model,
            "max_tokens": 4096,
            "system": system,
            "messages": [["role": "user", "content": prompt]],
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard status == 200 else {
            if status == 401 { throw ClaudeError(message: "Claude rejected the API key. Check it in Settings → Meeting Notes.") }
            let detail = (json?["error"] as? [String: Any])?["message"] as? String ?? "HTTP \(status)"
            throw ClaudeError(message: "Claude request failed: \(detail)")
        }
        let blocks = json?["content"] as? [[String: Any]] ?? []
        let text = blocks.compactMap { $0["text"] as? String }.joined()
        guard !text.isEmpty else { throw ClaudeError(message: "Claude returned an empty response.") }
        return text
    }
}
