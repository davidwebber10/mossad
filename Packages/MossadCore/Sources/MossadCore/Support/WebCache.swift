import Foundation

/// No answer from the web is kept on disk. URLSession keeps them in the app's cache folder by itself: a whole
/// transcript from the transcription service stayed there after its meeting was deleted.
public enum WebCache {
    /// Where the system keeps the answers of this app.
    public static var folder: URL? {
        guard let id = Bundle.main.bundleIdentifier else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?.appendingPathComponent(id)
    }

    /// Before the first request of a process. `folder` also loses what an older build kept there; nil leaves it.
    public static func turnOff(removing folder: URL? = nil) {
        URLCache.shared = URLCache(memoryCapacity: 0, diskCapacity: 0)
        guard let folder else { return }
        for name in ["Cache.db", "Cache.db-wal", "Cache.db-shm", "fsCachedData"] { try? FileManager.default.removeItem(at: folder.appendingPathComponent(name)) }
    }
}
