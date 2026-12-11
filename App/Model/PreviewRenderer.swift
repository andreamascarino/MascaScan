import CoreGraphics
import MascaScanCore

/// Anteprime per lo schermo: pagina decodificata (già ritagliata alle righe valide), ridotta
/// e convertita nel modo colore scelto. Il file salvato invece usa la pagina a piena risoluzione.
enum PreviewRenderer {
    /// Lato lungo massimo dell'anteprima in pixel: basta per uno schermo Retina e tiene bassa la memoria.
    static let maxDimension = 2000

    static func render(_ page: ScannedPage, mode: ColorMode) throws(ScanError) -> CGImage {
        let full = try PageExporter.cgImage(from: page)
        let reduced = downscaled(full) ?? full
        return try ColorConversion.convert(reduced, to: mode)
    }

    /// Riduce l'immagine se supera `maxDimension`; `nil` se non serve o se non riesce.
    static func downscaled(_ image: CGImage) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maxDimension else { return nil }
        let scale = Double(maxDimension) / Double(longest)
        let width = max(1, Int((Double(image.width) * scale).rounded()))
        let height = max(1, Int((Double(image.height) * scale).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: space,
                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }
}
