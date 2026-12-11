import Foundation

/// Disposizione dei pixel di un'immagine non compressa.
public enum PixelLayout: String, Sendable, Hashable, Codable {
    /// 1 byte per pixel, 0 = nero, 255 = bianco.
    case gray8
    /// 3 byte per pixel, RGB.
    case rgb8

    public var bytesPerPixel: Int {
        switch self {
        case .gray8: 1
        case .rgb8: 3
        }
    }
}

/// Immagine non compressa, indipendente da framework Apple.
public struct RawImage: Sendable, Hashable {
    public let width: Int
    public let height: Int
    public let layout: PixelLayout
    public let bytesPerRow: Int
    public let pixels: Data

    /// Crea l'immagine controllando che i dati bastino. Lancia `ScanError.protocolViolation` altrimenti.
    public init(width: Int, height: Int, layout: PixelLayout, bytesPerRow: Int? = nil, pixels: Data) throws(ScanError) {
        let rowBytes = bytesPerRow ?? width * layout.bytesPerPixel
        guard width > 0, height > 0 else {
            throw .protocolViolation("Dimensioni immagine non valide: \(width)×\(height)")
        }
        guard rowBytes >= width * layout.bytesPerPixel else {
            throw .protocolViolation("bytesPerRow \(rowBytes) troppo piccolo per larghezza \(width)")
        }
        guard pixels.count >= rowBytes * height else {
            throw .protocolViolation("Dati immagine insufficienti: \(pixels.count) byte, attesi \(rowBytes * height)")
        }
        self.width = width
        self.height = height
        self.layout = layout
        self.bytesPerRow = rowBytes
        self.pixels = pixels
    }
}

/// Formato di un'immagine già codificata dallo scanner.
public enum EncodedImageType: String, Sendable, Hashable, Codable {
    case jpeg
    case png
    case tiff
}

/// Contenuto di una pagina scansionata.
public enum PageImage: Sendable, Hashable {
    case encoded(Data, EncodedImageType)
    case raw(RawImage)
}

/// Una pagina restituita da un motore.
public struct ScannedPage: Sendable, Hashable, Identifiable {
    public let id: UUID
    /// Posizione nella sequenza (0 = prima pagina).
    public let index: Int
    public let image: PageImage
    /// Risoluzione effettiva in DPI.
    public let resolution: Int
    /// Righe realmente valide quando l'immagine codificata dichiara un'altezza maggiore
    /// (Brother con ADF: il JPEG dichiara 11000 righe, quelle vere sono il contatore `lines`).
    /// `nil` = usa l'altezza dell'immagine.
    public let validLineCount: Int?

    public init(id: UUID = UUID(), index: Int, image: PageImage, resolution: Int, validLineCount: Int? = nil) {
        self.id = id
        self.index = index
        self.image = image
        self.resolution = resolution
        self.validLineCount = validLineCount
    }
}

/// Eventi emessi durante una scansione.
public enum ScanEvent: Sendable, Hashable {
    /// Avanzamento: frazione tra 0 e 1 se nota, più un messaggio per l'utente.
    case progress(fraction: Double?, message: String)
    case page(ScannedPage)
    case finished(pageCount: Int)
}
