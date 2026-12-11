import AVFoundation
import Foundation

/// Silence over the seconds where a hidden number was said. Both tracks go silent there: the microphone also hears
/// the other side through the speakers.
enum HiddenAudio {
    struct NotSilenced: LocalizedError {
        let underlying: String
        var errorDescription: String? { "A hidden number could not be silenced in the audio: \(underlying)" }
    }

    /// Safe to run again. A track that is not there has nothing to silence.
    static func silence(_ spans: [ClosedRange<TimeInterval>], in dir: URL) throws {
        guard !spans.isEmpty else { return }
        for track in [Track.me, .them] {
            let url = dir.appendingPathComponent(track.fileName)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            do { try silenceAudioFile(url, spans: spans) } catch { throw NotSilenced(underlying: error.localizedDescription) }
        }
    }
}
