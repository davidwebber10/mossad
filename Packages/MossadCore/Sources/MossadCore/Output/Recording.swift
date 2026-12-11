import AVFoundation
import Foundation

/// The file a person listens to: both tracks mixed to mono AAC, about 14 MB an hour. The raw tracks are
/// 16-bit 16 kHz (about 115 MB an hour each) and are deleted after the retention period; this file is kept.
public enum Recording {
    public static let fileName = "recording.m4a"
    static let bitRate = 32_000

    public struct NoTracks: Error {}

    public static func url(in dir: URL) -> URL { dir.appendingPathComponent(fileName) }

    /// Never fails a step: without a recording the raw tracks are simply kept longer.
    public static func makeIfMissing(in dir: URL) {
        // One encoder for a folder at a time. A second one (the pipeline's write step and the app's later pass for
        // the same meeting) waits, and then finds the file: two encoders once wrote the same partial file, and a
        // half file got the final name for some seconds.
        let key = dir.standardizedFileURL.path
        busy.lock()
        while inProgress.contains(key) { busy.wait() }
        inProgress.insert(key)
        busy.unlock()
        defer {
            busy.lock()
            inProgress.remove(key)
            busy.broadcast()
            busy.unlock()
        }
        guard !FileManager.default.fileExists(atPath: url(in: dir).path) else { return }
        do { try make(in: dir) } catch { Log.error("Recording for \(dir.lastPathComponent) failed: \(error)") }
    }

    private static let busy = NSCondition()
    nonisolated(unsafe) private static var inProgress: Set<String> = []

    /// The folders of the written calls that have no recording yet: calls from before this feature, and calls
    /// written while another call recorded.
    /// `hasBackup` says whether a record's recording is in a backup that this Mac can read; see `Retention.sweep`.
    public static func missing(audioRoot: URL, hasBackup: (CallRecord) -> Bool = { $0.cloudKey != nil }) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: audioRoot, includingPropertiesForKeys: nil)) ?? []).filter { dir in
            // The file check first: nearly every call has its recording, and then its record is not read at all.
            guard !FileManager.default.fileExists(atPath: url(in: dir).path),
                  let r = try? RecordCache.shared.record(in: dir), r.status == .written, r.moveTo == nil else { return false }
            // A recording that lives in the archive, or whose tracks are gone (the 30 day rule), cannot be made
            // again here. Listing it gave one false error line for each such meeting at each pass.
            guard !hasBackup(r) else { return false }
            return [Track.me, .them].contains { FileManager.default.fileExists(atPath: dir.appendingPathComponent($0.fileName).path) }
        }
    }

    /// Makes the recording for written calls that have none yet.
    public static func backfill(audioRoot: URL) {
        for dir in missing(audioRoot: audioRoot) { makeIfMissing(in: dir) }
    }

    private static let settings: [String: any Sendable] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: TrackWriter.sampleRate,
                                                           AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: bitRate]

    /// Writes the recording again with silence over the spans (seconds). The old file goes only when the new one is whole.
    static func silence(_ spans: [ClosedRange<TimeInterval>], in dir: URL) throws {
        let url = url(in: dir), temp = dir.appendingPathComponent("recording.partial.m4a")
        try? FileManager.default.removeItem(at: temp)
        let length: AVAudioFramePosition
        do {
            let file = try AVAudioFile(forReading: url), format = file.processingFormat
            length = file.length
            let out = try AVAudioFile(forWriting: temp, settings: settings.merging([AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: Int(format.channelCount)]) { $1 },
                                      commonFormat: .pcmFormatFloat32, interleaved: false)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 160_000)!
            while file.framePosition < length {
                let start = Double(file.framePosition)
                try file.read(into: buffer)
                guard buffer.frameLength > 0 else { break }
                for span in spans {
                    let from = max(0, Int(span.lowerBound * format.sampleRate - start)), to = min(Int(buffer.frameLength), Int(span.upperBound * format.sampleRate - start))
                    guard from < to else { continue }
                    for c in 0..<Int(format.channelCount) { memset(buffer.floatChannelData![c] + from, 0, (to - from) * MemoryLayout<Float>.size) }
                }
                try out.write(from: buffer)
            }
        }
        let made = try AVAudioFile(forReading: temp).length
        guard abs(made - length) < 16_000 else { throw NotWhole() }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
    }

    struct NotWhole: Error {}

    @discardableResult
    public static func make(in dir: URL) throws -> URL {
        let tracks = [Track.me, .them].compactMap { try? AVAudioFile(forReading: dir.appendingPathComponent($0.fileName)) }
        guard !tracks.isEmpty else { throw NoTracks() }
        let format = AVAudioFormat(standardFormatWithSampleRate: TrackWriter.sampleRate, channels: 1)!
        // Written under a temporary name so a crash never leaves a half file that looks finished.
        let temp = dir.appendingPathComponent("recording.partial.m4a")
        try? FileManager.default.removeItem(at: temp)
        do {
            let out = try AVAudioFile(forWriting: temp, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            let chunk: AVAudioFrameCount = 160_000
            let mix = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
            let read = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk)!
            while true {
                var frames: AVAudioFrameCount = 0
                memset(mix.floatChannelData![0], 0, Int(chunk) * MemoryLayout<Float>.size)
                for track in tracks where track.framePosition < track.length {
                    try track.read(into: read, frameCount: chunk)
                    let m = mix.floatChannelData![0], r = read.floatChannelData![0]
                    for i in 0..<Int(read.frameLength) { m[i] += r[i] }
                    frames = max(frames, read.frameLength)
                }
                guard frames > 0 else { break }
                let m = mix.floatChannelData![0]
                for i in 0..<Int(frames) { m[i] = max(-1, min(1, m[i])) }
                mix.frameLength = frames
                try out.write(from: mix)
            }
        }
        let url = url(in: dir)
        try? FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: temp, to: url)
        return url
    }
}
