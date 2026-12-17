import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia

struct AudioChunk {
    let url: URL
    /// Seconds from the start of the meeting to the start of this file.
    let offset: Double
}

/// Writes incoming audio into ~5-minute files. Short files keep on-device speech
/// recognition reliable and let a crash lose at most a few minutes.
final class ChunkedAudioWriter {
    private let directory: URL
    private let prefix: String
    private let startHost: Double
    private let chunkSeconds: Double = 300
    private let queue: DispatchQueue
    private var file: AVAudioFile?
    private var framesInChunk: AVAudioFramePosition = 0
    private var sampleRate: Double = 48000
    private var chunks: [AudioChunk] = []
    /// Loudest sample seen so far (0...1) — lets us tell "recorded silence" from "recorded sound".
    private(set) var peak: Float = 0
    var onLevel: ((Float) -> Void)?

    init(directory: URL, prefix: String, startHost: Double) {
        self.directory = directory
        self.prefix = prefix
        self.startHost = startHost
        self.queue = DispatchQueue(label: "meeting.audio.\(prefix)")
    }

    func write(_ buffer: AVAudioPCMBuffer, hostSeconds: Double) {
        queue.async { [self] in
            if file == nil {
                let url = directory.appendingPathComponent(String(format: "%@-%03d.caf", prefix, chunks.count))
                let f = buffer.format
                file = try? AVAudioFile(forWriting: url, settings: f.settings, commonFormat: f.commonFormat, interleaved: f.isInterleaved)
                guard file != nil else { return }
                sampleRate = f.sampleRate
                framesInChunk = 0
                chunks.append(AudioChunk(url: url, offset: max(0, hostSeconds - startHost)))
            }
            let level = Self.peakLevel(of: buffer)
            peak = max(peak, level)
            onLevel?(level)
            do { try file?.write(from: buffer) } catch { return }
            framesInChunk += AVAudioFramePosition(buffer.frameLength)
            if Double(framesInChunk) / sampleRate >= chunkSeconds { file = nil }
        }
    }

    private static func peakLevel(of buffer: AVAudioPCMBuffer) -> Float {
        let n = Int(buffer.frameLength)
        var peak: Float = 0
        if let data = buffer.floatChannelData {
            for c in 0..<Int(buffer.format.channelCount) {
                let ch = data[c]
                // Interleaved buffers hold all channels in channel 0.
                let count = buffer.format.isInterleaved ? n * Int(buffer.format.channelCount) : n
                for i in 0..<count { peak = max(peak, abs(ch[i])) }
                if buffer.format.isInterleaved { break }
            }
        } else if let data = buffer.int16ChannelData {
            for i in 0..<n { peak = max(peak, abs(Float(data[0][i])) / 32768) }
        }
        return peak
    }

    func finish() -> [AudioChunk] {
        queue.sync {
            file = nil
            return chunks
        }
    }
}

enum RecorderError: LocalizedError {
    case micDenied
    case noDisplay
    case noMic
    var errorDescription: String? {
        switch self {
        case .micDenied: return "Microphone access is off, so only the meeting audio from other participants is being recorded. Allow ActivityTracker under System Settings → Privacy & Security → Microphone to include your voice."
        case .noMic: return "This Mac has no working microphone (a Mac mini has none built in), so only the meeting audio from other participants is being recorded. Plug in a mic or headset to include your own voice."
        case .noDisplay: return "Could not start system-audio capture. Check Screen & System Audio Recording permission."
        }
    }
}

/// Captures the microphone (you) and system audio (everyone else on the call) to
/// separate tracks, so the transcript can tell "you" from "others".
final class MeetingRecorder: NSObject, SCStreamOutput, SCStreamDelegate {
    private var engine: AVAudioEngine?
    private var stream: SCStream?
    private var micWriter: ChunkedAudioWriter?
    private var systemWriter: ChunkedAudioWriter?
    /// Called (on a background queue) with the recent loudness of each track.
    var onMicLevel: ((Float) -> Void)?
    var onSystemLevel: ((Float) -> Void)?
    private(set) var micPeak: Float = 0
    private(set) var systemPeak: Float = 0
    private let sampleQueue = DispatchQueue(label: "meeting.system.samples")

    private static func hostSeconds() -> Double {
        CMClockGetTime(CMClockGetHostTimeClock()).seconds
    }

    /// Returns a warning when the microphone could not be used (e.g. a Mac mini has no
    /// built-in mic); system audio is still recorded in that case.
    func start(in folder: URL) async throws -> String? {
        let micAllowed = await AVCaptureDevice.requestAccess(for: .audio)
        let startHost = Self.hostSeconds()
        let mic = ChunkedAudioWriter(directory: folder, prefix: "mic", startHost: startHost)
        let system = ChunkedAudioWriter(directory: folder, prefix: "system", startHost: startHost)
        micWriter = mic
        systemWriter = system
        mic.onLevel = { [weak self] in self?.onMicLevel?($0) }
        system.onLevel = { [weak self] in self?.onSystemLevel?($0) }

        // System audio (the other participants).
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw RecorderError.noDisplay }
        let config = SCStreamConfiguration()
        config.capturesAudio = true
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48000
        config.channelCount = 2
        config.width = 2
        config.height = 2
        config.minimumFrameInterval = CMTime(value: 1, timescale: 1)
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: config, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: sampleQueue)
        try await stream.startCapture()
        self.stream = stream

        // Microphone (you) — optional: skipped if denied or if there is no input device.
        guard micAllowed else { return RecorderError.micDenied.errorDescription }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        // An invalid hardware format (no input device) makes installTap raise an
        // Objective-C exception that can't be caught — check first.
        let hw = input.inputFormat(forBus: 0)
        guard hw.sampleRate > 0, hw.channelCount > 0 else { return RecorderError.noMic.errorDescription }
        // format: nil lets the node use its own format, avoiding a mismatch crash.
        input.installTap(onBus: 0, bufferSize: 4096, format: nil) { buffer, time in
            let host = AVAudioTime.seconds(forHostTime: time.hostTime)
            mic.write(buffer, hostSeconds: host)
        }
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            return "Microphone could not start (\(error.localizedDescription))."
        }
        self.engine = engine
        return nil
    }

    func stop() async -> (mic: [AudioChunk], system: [AudioChunk]) {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        if let stream { try? await stream.stopCapture() }
        stream = nil
        let result = (mic: micWriter?.finish() ?? [], system: systemWriter?.finish() ?? [])
        micPeak = micWriter?.peak ?? 0
        systemPeak = systemWriter?.peak ?? 0
        micWriter = nil
        systemWriter = nil
        return result
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, sampleBuffer.isValid, let writer = systemWriter,
              let pcm = Self.pcmBuffer(from: sampleBuffer) else { return }
        writer.write(pcm, hostSeconds: sampleBuffer.presentationTimeStamp.seconds)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        Log.info("Meeting system-audio stream stopped: \(error.localizedDescription)")
    }

    private static func pcmBuffer(from sb: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let fd = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(fd) else { return nil }
        var description = asbd.pointee
        guard let format = AVAudioFormat(streamDescription: &description) else { return nil }
        let frames = AVAudioFrameCount(CMSampleBufferGetNumSamples(sb))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sb, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }
}
