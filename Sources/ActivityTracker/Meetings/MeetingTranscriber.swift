import Foundation
import Speech

struct Utterance {
    let speaker: String
    let start: Double
    let text: String
}

/// Turns recorded audio into timestamped text using Apple's speech recognizer
/// (on-device when the Mac supports it, so audio stays on this Mac).
enum MeetingTranscriber {
    /// Last recognizer problem, surfaced to the user when nothing could be transcribed.
    nonisolated(unsafe) static var lastError: String?

    static func authorize() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    static let dictationOffMessage = "Apple's speech recognition is switched off on this Mac (Siri and Dictation are disabled). Turn Dictation on in System Settings → Keyboard → Dictation, then try again."

    /// Quick check, before a meeting starts, that the recognizer will actually work.
    /// Returns a user-facing problem description, or nil if all is well.
    static func preflight() async -> String? {
        guard await authorize() else {
            return "Speech Recognition access is off. Allow ActivityTracker under System Settings → Privacy & Security → Speech Recognition."
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            return "Speech recognition isn't available for your Mac's language (\(Locale.current.identifier))."
        }
        return await withCheckedContinuation { cont in
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            var done = false
            func finish(_ v: String?) { if !done { done = true; cont.resume(returning: v) } }
            recognizer.recognitionTask(with: request) { _, error in
                if let error {
                    let text = error.localizedDescription
                    finish(text.localizedCaseInsensitiveContains("disabled") ? dictationOffMessage : nil)
                } else { finish(nil) }
            }
            request.endAudio()
            DispatchQueue.global().asyncAfter(deadline: .now() + 3) { finish(nil) }
        }
    }

    static func transcribe(_ chunks: [AudioChunk], speaker: String) async -> [Utterance] {
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.isAvailable else {
            lastError = "Speech recognizer is not available for language \(Locale.current.identifier)."
            return []
        }
        var result: [Utterance] = []
        for chunk in chunks {
            // Skip files that are effectively empty.
            if let size = try? chunk.url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size < 50_000 { continue }
            let segments = await recognize(chunk.url, with: recognizer)
            result += group(segments, offset: chunk.offset, speaker: speaker)
        }
        return result
    }

    private static func recognize(_ url: URL, with recognizer: SFSpeechRecognizer) async -> [SFTranscriptionSegment] {
        await withCheckedContinuation { cont in
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.shouldReportPartialResults = false
            request.addsPunctuation = true
            request.requiresOnDeviceRecognition = recognizer.supportsOnDeviceRecognition
            var finished = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !finished else { return }
                if let result, result.isFinal {
                    finished = true
                    cont.resume(returning: result.bestTranscription.segments)
                } else if let error {
                    finished = true
                    Log.info("Speech recognition: \(error.localizedDescription)")
                    MeetingTranscriber.lastError = error.localizedDescription.localizedCaseInsensitiveContains("disabled")
                        ? dictationOffMessage : error.localizedDescription
                    cont.resume(returning: [])
                }
            }
        }
    }

    /// Joins words into sentences-ish utterances, splitting on pauses.
    private static func group(_ segments: [SFTranscriptionSegment], offset: Double, speaker: String) -> [Utterance] {
        var out: [Utterance] = []
        var words: [String] = []
        var start = 0.0
        var lastEnd = 0.0
        func flush() {
            if !words.isEmpty { out.append(Utterance(speaker: speaker, start: offset + start, text: words.joined(separator: " "))) }
            words = []
        }
        for seg in segments {
            if !words.isEmpty && (seg.timestamp - lastEnd > 1.5 || words.count > 60) { flush() }
            if words.isEmpty { start = seg.timestamp }
            words.append(seg.substring)
            lastEnd = seg.timestamp + seg.duration
        }
        flush()
        return out
    }
}
