#if canImport(CoreGraphics)
import CoreGraphics
import Foundation

/// Conversione del modo colore dopo la scansione.
/// Alcuni motori (Brother) acquisiscono sempre a colori: scala di grigi e bianco e nero si ottengono qui,
/// così anteprima e file salvato rispettano `ScanSettings.colorMode`.
public enum ColorConversion {
    /// Soglia del bianco e nero: sotto è nero, da qui in su è bianco.
    public static let blackAndWhiteThreshold: UInt8 = 128

    /// Converte un'immagine nel modo colore richiesto.
    /// - `.color`: l'immagine torna invariata (un'immagine già in grigio non viene colorata).
    /// - `.grayscale`: grigio a 8 bit (DeviceGray).
    /// - `.blackAndWhite`: grigio a 8 bit con soli valori 0 e 255, soglia 128.
    public static func convert(_ image: CGImage, to mode: ColorMode) throws(ScanError) -> CGImage {
        switch mode {
        case .color:
            return image
        case .grayscale, .blackAndWhite:
            let context = try grayContext(drawing: image, threshold: mode == .blackAndWhite ? blackAndWhiteThreshold : nil)
            guard let result = context.makeImage() else {
                throw .io("impossibile creare l'immagine convertita \(image.width)×\(image.height)")
            }
            return result
        }
    }

    /// Pixel in grigio a 8 bit dell'immagine, con soglia opzionale (bianco e nero).
    /// Serve per ricostruire una `ScannedPage` convertita senza passare da un file.
    public static func grayPixels(of image: CGImage, threshold: UInt8? = nil) throws(ScanError) -> RawImage {
        let context = try grayContext(drawing: image, threshold: threshold)
        guard let base = context.data else {
            throw .io("impossibile leggere i pixel convertiti")
        }
        let data = Data(bytes: base, count: context.bytesPerRow * context.height)
        return try RawImage(width: context.width, height: context.height, layout: .gray8, bytesPerRow: context.bytesPerRow, pixels: data)
    }

    /// Disegna l'immagine in un contesto DeviceGray a 8 bit e, se richiesto, applica la soglia.
    private static func grayContext(drawing image: CGImage, threshold: UInt8?) throws(ScanError) -> CGContext {
        let width = image.width, height = image.height
        guard width > 0, height > 0,
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceGray(),
                  bitmapInfo: CGImageAlphaInfo.none.rawValue
              ) else {
            throw .io("impossibile creare il contesto in scala di grigi \(width)×\(height)")
        }
        // Fondo bianco: le eventuali zone trasparenti diventano carta, non nero.
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .none
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        if let threshold, let base = context.data {
            let count = context.bytesPerRow * height
            let pixels = base.bindMemory(to: UInt8.self, capacity: count)
            for offset in 0..<count {
                pixels[offset] = pixels[offset] < threshold ? 0 : 255
            }
        }
        return context
    }
}

#if canImport(ImageIO) && canImport(PDFKit) && canImport(AppKit)
extension ColorConversion {
    /// Immagine di una pagina (già ritagliata alle righe valide) nel modo colore richiesto.
    public static func cgImage(from page: ScannedPage, mode: ColorMode) throws(ScanError) -> CGImage {
        try convert(try PageExporter.cgImage(from: page), to: mode)
    }

    /// Pagina equivalente nel modo colore richiesto, pronta per `PageExporter`.
    /// A colori la pagina torna invariata; negli altri modi diventa un'immagine raw in grigio a 8 bit
    /// (già ritagliata alle righe valide), con lo stesso identificativo, indice e risoluzione.
    public static func convertedPage(_ page: ScannedPage, to mode: ColorMode) throws(ScanError) -> ScannedPage {
        guard mode != .color else { return page }
        let source = try PageExporter.cgImage(from: page)
        let raw = try grayPixels(of: source, threshold: mode == .blackAndWhite ? blackAndWhiteThreshold : nil)
        return ScannedPage(id: page.id, index: page.index, image: .raw(raw), resolution: page.resolution)
    }

    /// Converte tutte le pagine; da passare a `PageExporter.write`.
    public static func convertedPages(_ pages: [ScannedPage], to mode: ColorMode) throws(ScanError) -> [ScannedPage] {
        var result: [ScannedPage] = []
        result.reserveCapacity(pages.count)
        for page in pages {
            result.append(try convertedPage(page, to: mode))
        }
        return result
    }
}
#endif
#endif
