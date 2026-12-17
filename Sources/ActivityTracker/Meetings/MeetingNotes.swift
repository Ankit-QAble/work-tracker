import Foundation
import AppKit
import Combine

struct MeetingRecord: Identifiable, Hashable {
    let id: String          // folder name, e.g. 2026-12-18_093000
    let folder: URL
    let date: Date
    let durationMinutes: Int
    var minutesURL: URL { folder.appendingPathComponent("mom.md") }
    var transcriptURL: URL { folder.appendingPathComponent("transcript.txt") }
    var hasMinutes: Bool { FileManager.default.fileExists(atPath: minutesURL.path) }
    var audioURL: URL { folder.appendingPathComponent("meeting-audio.m4a") }
    var hasFullAudio: Bool { FileManager.default.fileExists(atPath: audioURL.path) }
    var hasAudio: Bool {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).contains { $0.hasSuffix(".caf") }
    }
    var hasTranscript: Bool { FileManager.default.fileExists(atPath: transcriptURL.path) }
}

extension Notification.Name {
    static let showMeetingNotes = Notification.Name("showMeetingNotes")
}

/// Records a meeting, transcribes it on-device, and asks Claude for the minutes.
final class MeetingNotes: ObservableObject {
    static let shared = MeetingNotes()

    enum State: Equatable {
        case idle
        case recording(since: Date)
        case processing(String)
    }

    static let keyAccount = "anthropic-api-key"
    static let keyService = "com.ankit.activitytracker.anthropic"

    @Published private(set) var state: State = .idle
    @Published private(set) var meetings: [MeetingRecord] = []
    @Published var message: String = ""
    @Published var messageIsError = false
    @Published var showKeyboardSettingsHint = false
    @Published var micLevel: Float = 0
    @Published var systemLevel: Float = 0
    private var lastLevelUpdate = Date.distantPast

    private let recorder = MeetingRecorder()
    private var currentFolder: URL?

    private static var root: URL {
        DatabaseManager.appSupportDirectory.appendingPathComponent("meetings", isDirectory: true)
    }

    private init() { reload() }

    var userName: String { UserDefaults.standard.string(forKey: "meetingUserName") ?? "" }
    var context: String { UserDefaults.standard.string(forKey: "meetingContext") ?? "" }
    var keepAudio: Bool { UserDefaults.standard.object(forKey: "meetingKeepAudio") as? Bool ?? true }
    var apiKey: String { PasswordStore.load(account: Self.keyAccount, service: Self.keyService) ?? "" }

    private func say(_ text: String, error: Bool = false) {
        DispatchQueue.main.async { self.message = text; self.messageIsError = error }
    }

    func reload() {
        let fm = FileManager.default
        let names = (try? fm.contentsOfDirectory(atPath: Self.root.path)) ?? []
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd_HHmmss"
        let list: [MeetingRecord] = names.compactMap { name in
            guard let date = parser.date(from: name) else { return nil }
            let folder = Self.root.appendingPathComponent(name)
            let minutes = (try? String(contentsOf: folder.appendingPathComponent("duration.txt"), encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 0
            return MeetingRecord(id: name, folder: folder, date: date, durationMinutes: minutes)
        }.sorted { $0.date > $1.date }
        DispatchQueue.main.async { self.meetings = list }
    }

    // MARK: Recording

    func start() {
        guard state == .idle else { return }
        let folderName = { () -> String in
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd_HHmmss"; return f.string(from: Date())
        }()
        let folder = Self.root.appendingPathComponent(folderName, isDirectory: true)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            return say("Could not create the meeting folder: \(error.localizedDescription)", error: true)
        }
        currentFolder = folder
        say("Starting…")
        showKeyboardSettingsHint = false
        Task {
            // Recording still goes ahead if speech recognition isn't ready — the audio is
            // saved either way and can be transcribed later.
            let speechProblem = await MeetingTranscriber.preflight()
            do {
                recorder.onMicLevel = { [weak self] in self?.noteLevel(mic: $0) }
                recorder.onSystemLevel = { [weak self] in self?.noteLevel(system: $0) }
                let warning = try await recorder.start(in: folder)
                await MainActor.run {
                    self.state = .recording(since: Date())
                    self.showKeyboardSettingsHint = speechProblem == MeetingTranscriber.dictationOffMessage
                    if let speechProblem {
                        self.say("Recording the audio, but it can't be transcribed yet: \(speechProblem)", error: true)
                    } else {
                        self.say(warning.map { "Recording (limited): \($0)" } ?? "Recording. Click Stop when the meeting ends.", error: warning != nil)
                    }
                }
            } catch {
                try? FileManager.default.removeItem(at: folder)
                await MainActor.run { self.state = .idle; self.say(error.localizedDescription, error: true) }
            }
        }
    }

    private func noteLevel(mic: Float? = nil, system: Float? = nil) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelUpdate) > 0.15 else { return }
        lastLevelUpdate = now
        DispatchQueue.main.async {
            if let mic { self.micLevel = mic }
            if let system { self.systemLevel = system }
        }
    }

    func stop() {
        guard case .recording(let since) = state, let folder = currentFolder else { return }
        state = .processing("Finishing audio…")
        let minutes = max(1, Int((Date().timeIntervalSince(since) / 60).rounded()))
        Task.detached { [self] in
            let chunks = await recorder.stop()
            try? "\(minutes)".write(to: folder.appendingPathComponent("duration.txt"), atomically: true, encoding: .utf8)
            await process(folder: folder, mic: chunks.mic, system: chunks.system, date: since, minutes: minutes,
                          peak: max(recorder.micPeak, recorder.systemPeak))
        }
    }

    private func setProcessing(_ text: String) {
        DispatchQueue.main.async { self.state = .processing(text) }
    }

    /// Whole post-meeting pipeline: save one full-length audio file, transcribe,
    /// write the minutes, then open the meeting folder.
    private func process(folder: URL, mic: [AudioChunk], system: [AudioChunk], date: Date, minutes: Int,
                         peak: Float? = nil, openWhenDone: Bool = true) async {
        setProcessing("Saving the full recording…")
        let audio = await AudioMerger.merge(mic: mic, system: system, into: folder.appendingPathComponent("meeting-audio.m4a"))

        let transcribed = await transcribeAndWrite(folder: folder, mic: mic, system: system, date: date, minutes: minutes, peak: peak)

        // The raw 5-minute pieces are only needed until the transcript exists.
        if transcribed && audio != nil { removeChunks(in: folder) }
        if transcribed && !keepAudio { removeAudio(in: folder) }
        DispatchQueue.main.async { self.reload() }
        if openWhenDone {
            DispatchQueue.main.async { NSWorkspace.shared.open(folder) }
        }
    }

    /// Returns true when a transcript was saved.
    private func transcribeAndWrite(folder: URL, mic: [AudioChunk], system: [AudioChunk], date: Date, minutes: Int, peak: Float?) async -> Bool {
        setProcessing("Transcribing…")
        guard await MeetingTranscriber.authorize() else {
            DispatchQueue.main.async { self.state = .idle }
            say("Speech Recognition access is off, so the recording could not be transcribed. Allow it under System Settings → Privacy & Security → Speech Recognition. The audio is saved in the meeting folder.", error: true)
            return false
        }
        let me = userName.trimmingCharacters(in: .whitespaces).isEmpty ? "You" : userName
        async let mine = MeetingTranscriber.transcribe(mic, speaker: me)
        async let theirs = MeetingTranscriber.transcribe(system, speaker: "Others")
        let utterances = (await mine + (await theirs)).sorted { $0.start < $1.start }

        guard !utterances.isEmpty else {
            DispatchQueue.main.async { self.state = .idle; self.reload() }
            let heard = peak ?? 1
            if let problem = MeetingTranscriber.lastError {
                let off = problem == MeetingTranscriber.dictationOffMessage
                DispatchQueue.main.async { self.showKeyboardSettingsHint = off }
                say("\(problem) The full recording is saved — use “Transcribe again” once it's fixed.", error: true)
            } else if heard < 0.002 {
                say("The recording was completely silent. This Mac captures the meeting audio that plays through its speakers/headphones, plus a microphone if one is connected. If people were talking in the room, connect a microphone (a Mac mini has none built in); if it was a call, check the call audio was playing on this Mac.", error: true)
            } else {
                say("Audio was recorded but no speech could be recognised. The recording is saved in the meeting folder.", error: true)
            }
            return false
        }

        let dateFmt = DateFormatter(); dateFmt.dateStyle = .full; dateFmt.timeStyle = .short
        var transcript = ""
        for u in utterances {
            let t = Int(u.start)
            transcript += String(format: "[%02d:%02d:%02d] %@: %@\n", t / 3600, (t % 3600) / 60, t % 60, u.speaker, u.text)
        }
        try? ("Meeting recorded \(dateFmt.string(from: date)) (~\(minutes) min)\n\n" + transcript)
            .write(to: folder.appendingPathComponent("transcript.txt"), atomically: true, encoding: .utf8)

        await generateMinutes(folder: folder, transcript: transcript, date: date, minutes: minutes)
        return true
    }

    /// Also used to retry after fixing the API key.
    func generateMinutes(folder: URL, transcript: String, date: Date, minutes: Int) async {
        let key = apiKey
        guard !key.isEmpty || LocalClaude.find() != nil else {
            DispatchQueue.main.async { self.state = .idle; self.reload() }
            return say("Transcript saved. To get the minutes: add a Claude API key, or press “Copy prompt” and paste it into the Claude app.", error: true)
        }
        setProcessing("Asking Claude to write the minutes…")
        let dateFmt = DateFormatter(); dateFmt.dateStyle = .full; dateFmt.timeStyle = .short
        do {
            let mom: String
            if !key.isEmpty {
                mom = try await ClaudeClient.generateMinutes(
                    transcript: transcript, meetingDate: dateFmt.string(from: date), durationMinutes: minutes,
                    userName: userName, context: context, apiKey: key)
            } else {
                let p = ClaudeClient.prompts(transcript: transcript, meetingDate: dateFmt.string(from: date),
                                             durationMinutes: minutes, userName: userName, context: context)
                mom = try await LocalClaude.run(system: p.system, prompt: p.user)
            }
            try mom.write(to: folder.appendingPathComponent("mom.md"), atomically: true, encoding: .utf8)
            DispatchQueue.main.async { self.state = .idle; self.reload() }
            say("Minutes of Meeting are ready.")
            DispatchQueue.main.async { NotificationCenter.default.post(name: .showMeetingNotes, object: folder.lastPathComponent) }
        } catch {
            DispatchQueue.main.async { self.state = .idle; self.reload() }
            say("Transcript saved, but the minutes failed: \(error.localizedDescription)", error: true)
        }
    }

    func retranscribe(_ record: MeetingRecord) {
        guard state == .idle else { return }
        func chunks(_ prefix: String) -> [AudioChunk] {
            let names = ((try? FileManager.default.contentsOfDirectory(atPath: record.folder.path)) ?? [])
                .filter { $0.hasPrefix(prefix) && $0.hasSuffix(".caf") }.sorted()
            return names.enumerated().map { AudioChunk(url: record.folder.appendingPathComponent($0.element), offset: Double($0.offset) * 300) }
        }
        let mic = chunks("mic"), system = chunks("system")
        guard !mic.isEmpty || !system.isEmpty else { return say("No audio files are left for this meeting.", error: true) }
        state = .processing("Transcribing…")
        Task.detached { [self] in
            await process(folder: record.folder, mic: mic, system: system, date: record.date,
                          minutes: max(1, record.durationMinutes), openWhenDone: false)
        }
    }

    func regenerateMinutes(for record: MeetingRecord) {
        guard state == .idle, let text = try? String(contentsOf: record.transcriptURL, encoding: .utf8) else { return }
        state = .processing("Asking Claude to write the minutes…")
        Task.detached { [self] in
            await generateMinutes(folder: record.folder, transcript: text, date: record.date, minutes: max(1, record.durationMinutes))
        }
    }

    private func removeChunks(in folder: URL) {
        let fm = FileManager.default
        for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasSuffix(".caf") {
            try? fm.removeItem(at: folder.appendingPathComponent(name))
        }
    }

    private func removeAudio(in folder: URL) {
        removeChunks(in: folder)
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("meeting-audio.m4a"))
    }

    /// The full prompt (instructions + transcript), to paste into the Claude app.
    func promptText(for record: MeetingRecord) -> String? {
        guard let transcript = try? String(contentsOf: record.transcriptURL, encoding: .utf8) else { return nil }
        let f = DateFormatter(); f.dateStyle = .full; f.timeStyle = .short
        let p = ClaudeClient.prompts(transcript: transcript, meetingDate: f.string(from: record.date),
                                     durationMinutes: max(1, record.durationMinutes), userName: userName, context: context)
        return p.system + "\n\n" + p.user
    }

    func delete(_ record: MeetingRecord) {
        try? FileManager.default.removeItem(at: record.folder)
        reload()
    }
}
