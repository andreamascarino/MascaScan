#if canImport(ImageIO) && canImport(PDFKit) && canImport(AppKit)
import Foundation
import PDFKit
import Testing
@testable import MascaScanCore

@Suite("Esportazione JPG e PDF")
struct PageExporterTests {
    private func pages(_ count: Int, mode: ColorMode = .color) throws -> [ScannedPage] {
        try (0..<count).map { index in
            let raw = try TestPattern.make(paper: .a5, dpi: 50, colorMode: mode, pageNumber: index + 1)
            return ScannedPage(index: index, image: .raw(raw), resolution: 50)
        }
    }

    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mascascan-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("JPG: inizia con FFD8 e conserva le dimensioni")
    func jpeg() throws {
        let page = try pages(1, mode: .grayscale)[0]
        let data = try PageExporter.jpegData(for: page, quality: 0.8)
        #expect(data.prefix(2) == Data([0xFF, 0xD8]))
        let decoded = try PageExporter.cgImage(from: ScannedPage(index: 0, image: .encoded(data, .jpeg), resolution: 50))
        #expect(decoded.width == PaperSize.a5.pixels(atDPI: 50).width)
    }

    @Test("validLineCount ritaglia l'altezza dichiarata")
    func cropsToValidLines() throws {
        let raw = try TestPattern.make(paper: .a5, dpi: 50, colorMode: .color, pageNumber: 1)
        let image = try PageExporter.cgImage(from: ScannedPage(index: 0, image: .raw(raw), resolution: 50, validLineCount: 100))
        #expect(image.height == 100)
        #expect(image.width == raw.width)
    }

    @Test("PDF multipagina: un file con tre pagine A5")
    func multipagePDF() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = try PageExporter.write(try pages(3), settings: ScanSettings(outputFormat: .pdf, multipagePDF: true), to: dir.appendingPathComponent("scansione.pdf"))
        #expect(urls.count == 1)
        let document = try #require(PDFDocument(url: urls[0]))
        #expect(document.pageCount == 3)
        let box = try #require(document.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(box.width - 148 / 25.4 * 72) < 2)
    }

    @Test("JPG con più pagine: file numerati")
    func numberedJPEGs() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = try PageExporter.write(try pages(2), settings: ScanSettings(outputFormat: .jpeg), to: dir.appendingPathComponent("doc.jpg"))
        #expect(urls.map(\.lastPathComponent) == ["doc-1.jpg", "doc-2.jpg"])
        #expect(urls.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }
}
#endif
