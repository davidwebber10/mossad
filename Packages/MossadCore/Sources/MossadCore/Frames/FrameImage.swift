import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Small copies of a saved frame, decoded at the size asked for and never at full size first.
public enum FrameImage {
    /// The long edge of a picture handed to another AI app.
    public static let sharedLongEdge = 1568

    public static func thumbnail(at url: URL, longEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: longEdge,
                                        kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The frame as JPEG data, its long edge at most `longEdge`.
    public static func jpeg(at url: URL, longEdge: Int = sharedLongEdge, quality: Double = 0.8) -> Data? {
        guard let image = thumbnail(at: url, longEdge: longEdge) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    /// Written beside the final name and moved, so a reader never sees half a picture.
    static func writeHEIC(_ image: CGImage, to url: URL, quality: Double = 0.6) -> Bool {
        let temp = url.deletingLastPathComponent().appendingPathComponent("." + url.lastPathComponent + ".tmp")
        guard let destination = CGImageDestinationCreateWithURL(temp as CFURL, UTType.heic.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
        do {
            try? FileManager.default.removeItem(at: url)
            try FileManager.default.moveItem(at: temp, to: url)
            return true
        } catch {
            try? FileManager.default.removeItem(at: temp)
            return false
        }
    }

    /// Black over these words in the saved picture. False when the picture could not be read or written.
    static func cover(_ words: [ScreenWord], at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        let w = Double(image.width), h = Double(image.height)
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 0, alpha: 1))
        for word in words {
            // A little larger than the word: the boxes are the recognizer's, and tight. They count from the top left.
            let pad = word.height * 0.2
            c.fill(CGRect(x: word.x * w - pad * h, y: (1 - word.y - word.height - pad) * h, width: word.width * w + 2 * pad * h, height: (word.height + 2 * pad) * h))
        }
        guard let out = c.makeImage() else { return false }
        return writeHEIC(out, to: url)
    }
}
