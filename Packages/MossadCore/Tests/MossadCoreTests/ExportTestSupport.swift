import Foundation
import PDFKit
@testable import MossadCore

/// Writes a sample export for a look by eye, only when `MOSSAD_EXPORT_SAMPLES` names a folder.
enum ExportSamples {
    static func write(_ result: ExportResult, _ file: String) {
        guard let folder = ProcessInfo.processInfo.environment["MOSSAD_EXPORT_SAMPLES"], !folder.isEmpty else { return }
        let url = URL(fileURLWithPath: folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try? result.data().write(to: url.appendingPathComponent(file), options: .atomic)
    }
}

/// The text of every page of a PDF, as PDFKit reads it.
func pdfText(_ data: Data) -> String {
    PDFDocument(data: data)?.string ?? ""
}
