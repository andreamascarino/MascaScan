#if canImport(ImageIO) && canImport(PDFKit) && canImport(AppKit)
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// Conversione delle pagine in CGImage e scrittura su disco: JPG con ImageIO, PDF con PDFKit.
/// Disponibile solo su macOS; il resto del pacchetto non dipende da questo file.
public enum PageExporter {
    /// Crea un CGImage da una pagina, raw o già codificata.
    public static func cgImage(from page: ScannedPage) throws(ScanError) -> CGImage {
        let image = try decodedImage(from: page)
        if let lines = page.validLineCount, lines > 0, lines < image.height,
           let cropped = image.cropping(to: CGRect(x: 0, y: 0, width: image.width, height: lines)) {
            return cropped
        }
        return image
    }

    private static func decodedImage(from page: ScannedPage) throws(ScanError) -> CGImage {
        switch page.image {
        case let .encoded(data, _):
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
                throw .protocolViolation("immagine codificata non leggibile")
            }
            return image
        case let .raw(raw):
            let space: CGColorSpace? = switch raw.layout {
            case .gray8: CGColorSpace(name: CGColorSpace.genericGrayGamma2_2)
            case .rgb8: CGColorSpace(name: CGColorSpace.sRGB)
            }
            guard let space,
                  let provider = CGDataProvider(data: raw.pixels as CFData),
                  let image = CGImage(
                      width: raw.width,
                      height: raw.height,
                      bitsPerComponent: 8,
                      bitsPerPixel: 8 * raw.layout.bytesPerPixel,
                      bytesPerRow: raw.bytesPerRow,
                      space: space,
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                      provider: provider,
                      decode: nil,
                      shouldInterpolate: true,
                      intent: .defaultIntent
                  ) else {
                throw .io("impossibile creare l'immagine \(raw.width)×\(raw.height)")
            }
            return image
        }
    }

    /// JPG di una pagina, con DPI nei metadati.
    public static func jpegData(for page: ScannedPage, quality: Double) throws(ScanError) -> Data {
        let image = try cgImage(from: page)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw .io("impossibile creare il JPG")
        }
        let properties: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: quality,
            kCGImagePropertyDPIWidth: page.resolution,
            kCGImagePropertyDPIHeight: page.resolution,
        ]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw .io("scrittura JPG non riuscita") }
        return data as Data
    }

    /// PDF con una pagina per scansione, alle dimensioni fisiche reali.
    public static func pdfDocument(for pages: [ScannedPage], quality: Double) throws(ScanError) -> PDFDocument {
        let document = PDFDocument()
        for page in pages {
            let image = try cgImage(from: page)
            let dpi = Double(max(page.resolution, 1))
            let size = NSSize(width: Double(image.width) * 72 / dpi, height: Double(image.height) * 72 / dpi)
            let nsImage = NSImage(cgImage: image, size: size)
            let options: [PDFPage.ImageInitializationOption: Any] = [
                .mediaBox: NSRect(origin: .zero, size: size),
                .compressionQuality: quality,
            ]
            guard let pdfPage = PDFPage(image: nsImage, options: options) else {
                throw .io("impossibile creare la pagina PDF \(page.index + 1)")
            }
            document.insert(pdfPage, at: document.pageCount)
        }
        return document
    }

    /// Scrive le pagine secondo le impostazioni e restituisce i file creati.
    /// - JPG: una pagina → `url`; più pagine → `nome-1.jpg`, `nome-2.jpg`, …
    /// - PDF multipagina → un solo file; altrimenti un PDF per pagina con la stessa regola dei nomi.
    @discardableResult
    public static func write(_ pages: [ScannedPage], settings: ScanSettings, to url: URL) throws(ScanError) -> [URL] {
        guard !pages.isEmpty else { throw .io("nessuna pagina da salvare") }
        do {
            switch settings.outputFormat {
            case .jpeg:
                let targets = destinations(for: url, count: pages.count, ext: "jpg")
                for (page, target) in zip(pages, targets) {
                    try jpegData(for: page, quality: settings.jpegQuality).write(to: target, options: .atomic)
                }
                return targets
            case .pdf:
                if settings.multipagePDF || pages.count == 1 {
                    let target = url.pathExtension.lowercased() == "pdf" ? url : url.appendingPathExtension("pdf")
                    try writePDF(pdfDocument(for: pages, quality: settings.jpegQuality), to: target)
                    return [target]
                }
                let targets = destinations(for: url, count: pages.count, ext: "pdf")
                for (page, target) in zip(pages, targets) {
                    try writePDF(pdfDocument(for: [page], quality: settings.jpegQuality), to: target)
                }
                return targets
            }
        } catch let error as ScanError {
            throw error
        } catch {
            throw .io(error.localizedDescription)
        }
    }

    static func destinations(for url: URL, count: Int, ext: String) -> [URL] {
        let base = url.pathExtension.isEmpty ? url : url.deletingPathExtension()
        guard count > 1 else { return [base.appendingPathExtension(ext)] }
        let folder = base.deletingLastPathComponent()
        let name = base.lastPathComponent
        return (1...count).map { folder.appendingPathComponent("\(name)-\($0)").appendingPathExtension(ext) }
    }

    private static func writePDF(_ document: PDFDocument, to url: URL) throws(ScanError) {
        guard document.write(to: url) else { throw .io("scrittura PDF non riuscita: \(url.lastPathComponent)") }
    }
}
#endif
