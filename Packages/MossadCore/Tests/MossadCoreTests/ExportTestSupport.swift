import Foundation
import PDFKit
import XCTest
@testable import MossadCore

/// Writes a sample export for a look by eye, only when `MOSSAD_EXPORT_SAMPLES` names a folder. Always checks that the
/// export never names the app: a PDF may be handed to the person it is about.
enum ExportSamples {
    static func write(_ result: ExportResult, _ file: String, sourceFile: StaticString = #filePath, line: UInt = #line) {
        let text: [String] = switch result.content {
        case .document(let d): d.allText
        case .table(let t): t.columns.map(\.title) + t.rows.flatMap { $0.compactMap { if case .text(let s) = $0 { s } else { nil } } }
        }
        for s in text where s.localizedCaseInsensitiveContains("Mossad") {
            XCTFail("\(file) names the app: \(s)", file: sourceFile, line: line)
        }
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
