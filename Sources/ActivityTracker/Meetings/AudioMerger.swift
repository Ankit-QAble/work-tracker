import Foundation
import AVFoundation

/// Combines the recorded pieces (your mic + the meeting's audio, ~5 minutes each)
/// into ONE playable file covering the whole meeting, with both sides mixed together.
enum AudioMerger {
    static func merge(mic: [AudioChunk], system: [AudioChunk], into output: URL) async -> URL? {
        let fm = FileManager.default
        if let size = try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1000 { return output }
        guard !(mic.isEmpty && system.isEmpty) else { return nil }

        let composition = AVMutableComposition()
        for group in [mic, system] where !group.isEmpty {
            // One track per source: pieces of one source never overlap, but mic and system do.
            guard let track = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            for chunk in group {
                let asset = AVURLAsset(url: chunk.url)
                guard let source = try? await asset.loadTracks(withMediaType: .audio).first,
                      let duration = try? await asset.load(.duration), duration.seconds > 0 else { continue }
                try? track.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: source,
                                           at: CMTime(seconds: chunk.offset, preferredTimescale: 600))
            }
        }
        guard composition.duration.seconds > 0,
              let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetAppleM4A) else { return nil }
        try? fm.removeItem(at: output)
        session.outputURL = output
        session.outputFileType = .m4a
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { cont.resume() }
        }
        if session.status == .completed { return output }
        Log.info("Audio merge failed: \(session.error?.localizedDescription ?? "unknown")")
        try? fm.removeItem(at: output)
        return nil
    }
}
