import CoreGraphics
import Foundation

public struct ExportPage: Equatable, Sendable {
    public var size: CGSize

    public init(size: CGSize) {
        self.size = size
    }

    public static let letter = ExportPage(size: CGSize(width: 612, height: 792))
    public static let a4 = ExportPage(size: CGSize(width: 595, height: 842))

    /// US Letter where the measurement system is US, else A4.
    public static func standard(for locale: Locale = .current) -> ExportPage {
        locale.measurementSystem == .us ? .letter : .a4
    }
}
