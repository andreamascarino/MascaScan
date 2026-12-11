#if canImport(CoreGraphics) && canImport(ImageIO) && canImport(PDFKit) && canImport(AppKit)
import CoreGraphics
import Foundation
import PDFKit
import Testing
@testable import MascaScanCore

@Suite("Conversione del modo colore")
struct ColorConversionTests {
    /// Immagine RGB 4×2: prima riga rosso, verde, blu, bianco; seconda nero, grigio scuro, grigio chiaro, giallo.
    private func sampleImage() throws -> CGImage {
        let pixels: [UInt8] = [
            255, 0, 0, 0, 255, 0, 0, 0, 255, 255, 255, 255,
            0, 0, 0, 60, 60, 60, 200, 200, 200, 255, 255, 0,
        ]
        let raw = try RawImage(width: 4, height: 2, layout: .rgb8, pixels: Data(pixels))
        return try PageExporter.cgImage(from: ScannedPage(index: 0, image: .raw(raw), resolution: 72))
    }

    private func colorPage(validLines: Int? = nil) throws -> ScannedPage {
        let raw = try TestPattern.make(paper: .a5, dpi: 50, colorMode: .color, pageNumber: 1)
        return ScannedPage(index: 2, image: .raw(raw), resolution: 50, validLineCount: validLines)
    }

    @Test("A colori l'immagine resta com'è")
    func colorIsUntouched() throws {
        let image = try sampleImage()
        let converted = try ColorConversion.convert(image, to: .color)
        #expect(converted === image)
    }

    @Test("Scala di grigi: un canale a 8 bit, stesse dimensioni")
    func grayscale() throws {
        let image = try sampleImage()
        let gray = try ColorConversion.convert(image, to: .grayscale)
        #expect(gray.width == 4)
        #expect(gray.height == 2)
        #expect(gray.bitsPerPixel == 8)
        #expect(gray.colorSpace?.model == .monochrome)
        let raw = try ColorConversion.grayPixels(of: image)
        let row0 = [UInt8](raw.pixels.prefix(4))
        let row1 = [UInt8](raw.pixels.dropFirst(raw.bytesPerRow).prefix(4))
        // Bianco e nero restano agli estremi; i grigi restano in ordine.
        #expect(row0[3] >= 250)
        #expect(row1[0] <= 5)
        #expect(row1[1] < row1[2])
        // I colori puri danno grigi intermedi.
        #expect(row0[0] > 10 && row0[0] < 245)
        #expect(row0[1] > 10 && row0[1] < 245)
    }

    @Test("Bianco e nero: solo 0 e 255, soglia 128")
    func blackAndWhite() throws {
        let image = try sampleImage()
        let raw = try ColorConversion.grayPixels(of: image, threshold: ColorConversion.blackAndWhiteThreshold)
        var values = Set<UInt8>()
        for y in 0..<raw.height {
            for x in 0..<raw.width { values.insert(raw.pixels[raw.pixels.startIndex + y * raw.bytesPerRow + x]) }
        }
        #expect(values == [0, 255])
        let row0 = [UInt8](raw.pixels.prefix(4))
        let row1 = [UInt8](raw.pixels.dropFirst(raw.bytesPerRow).prefix(4))
        #expect(row0[3] == 255) // bianco
        #expect(row1[0] == 0) // nero
        #expect(row1[1] == 0) // grigio scuro
        #expect(row1[2] == 255) // grigio chiaro
        let converted = try ColorConversion.convert(image, to: .blackAndWhite)
        #expect(converted.bitsPerPixel == 8)
        #expect(converted.width == 4)
    }

    @Test("Pagina convertita: stesso id, indice e risoluzione, immagine in grigio")
    func convertedPageKeepsIdentity() throws {
        let page = try colorPage()
        #expect(try ColorConversion.convertedPage(page, to: .color) == page)
        let gray = try ColorConversion.convertedPage(page, to: .grayscale)
        #expect(gray.id == page.id)
        #expect(gray.index == 2)
        #expect(gray.resolution == 50)
        guard case let .raw(raw) = gray.image else {
            Issue.record("attesa un'immagine raw")
            return
        }
        #expect(raw.layout == .gray8)
        #expect(raw.width == PaperSize.a5.pixels(atDPI: 50).width)
        #expect(raw.height == PaperSize.a5.pixels(atDPI: 50).height)
    }

    @Test("La conversione rispetta le righe valide dell'ADF")
    func convertedPageCropsValidLines() throws {
        let page = try colorPage(validLines: 100)
        let converted = try ColorConversion.convertedPage(page, to: .blackAndWhite)
        #expect(converted.validLineCount == nil)
        let image = try PageExporter.cgImage(from: converted)
        #expect(image.height == 100)
        #expect(try ColorConversion.cgImage(from: page, mode: .grayscale).height == 100)
    }

    @Test("JPEG a colori dal motore: salvato in grigio secondo le impostazioni")
    func encodedColorPageSavedAsGray() throws {
        let jpeg = try PageExporter.jpegData(for: try colorPage(), quality: 0.9)
        let page = ScannedPage(index: 0, image: .encoded(jpeg, .jpeg), resolution: 50)
        let converted = try ColorConversion.convertedPages([page], to: .grayscale)
        let saved = try PageExporter.jpegData(for: converted[0], quality: 0.8)
        let reread = try PageExporter.cgImage(from: ScannedPage(index: 0, image: .encoded(saved, .jpeg), resolution: 50))
        #expect(reread.colorSpace?.model == .monochrome)
        #expect(reread.width == PaperSize.a5.pixels(atDPI: 50).width)
    }

    @Test("PDF multipagina da pagine convertite")
    func pdfFromConvertedPages() throws {
        let pages = try ColorConversion.convertedPages([try colorPage(), try colorPage()], to: .blackAndWhite)
        let document = try PageExporter.pdfDocument(for: pages, quality: 0.8)
        #expect(document.pageCount == 2)
    }
}
#endif
