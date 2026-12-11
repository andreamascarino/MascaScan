import Foundation

public enum ScanSource: String, Sendable, Codable, CaseIterable, Hashable {
    case flatbed
    case feeder

    public var displayName: String {
        switch self {
        case .flatbed: "Piano"
        case .feeder: "Alimentatore (ADF)"
        }
    }
}

public enum ColorMode: String, Sendable, Codable, CaseIterable, Hashable {
    case color
    case grayscale
    case blackAndWhite

    public var displayName: String {
        switch self {
        case .color: "Colori"
        case .grayscale: "Scala di grigi"
        case .blackAndWhite: "Bianco e nero"
        }
    }
}

public enum OutputFormat: String, Sendable, Codable, CaseIterable, Hashable {
    case jpeg
    case pdf

    public var displayName: String {
        switch self {
        case .jpeg: "JPG"
        case .pdf: "PDF"
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: "jpg"
        case .pdf: "pdf"
        }
    }
}

public enum PaperSize: String, Sendable, Codable, CaseIterable, Hashable {
    case a4
    case a5
    case letter
    case legal

    public var displayName: String {
        switch self {
        case .a4: "A4"
        case .a5: "A5"
        case .letter: "Letter"
        case .legal: "Legal"
        }
    }

    /// Dimensioni in millimetri (larghezza, altezza).
    public var millimeters: (width: Double, height: Double) {
        switch self {
        case .a4: (210, 297)
        case .a5: (148, 210)
        case .letter: (215.9, 279.4)
        case .legal: (215.9, 355.6)
        }
    }

    /// Dimensioni in pixel alla risoluzione data.
    public func pixels(atDPI dpi: Int) -> (width: Int, height: Int) {
        let mm = millimeters
        let w = Int((mm.width / 25.4 * Double(dpi)).rounded())
        let h = Int((mm.height / 25.4 * Double(dpi)).rounded())
        return (w, h)
    }
}

/// Impostazioni scelte dall'utente per una scansione.
public struct ScanSettings: Sendable, Codable, Hashable {
    public var source: ScanSource
    public var colorMode: ColorMode
    public var resolution: Int
    public var paperSize: PaperSize
    public var outputFormat: OutputFormat
    /// Qualità JPEG tra 0 e 1.
    public var jpegQuality: Double
    /// Con l'ADF e il PDF: unisce tutte le pagine in un solo file.
    public var multipagePDF: Bool

    public init(
        source: ScanSource = .flatbed,
        colorMode: ColorMode = .color,
        resolution: Int = 300,
        paperSize: PaperSize = .a4,
        outputFormat: OutputFormat = .pdf,
        jpegQuality: Double = 0.85,
        multipagePDF: Bool = true
    ) {
        self.source = source
        self.colorMode = colorMode
        self.resolution = resolution
        self.paperSize = paperSize
        self.outputFormat = outputFormat
        self.jpegQuality = min(max(jpegQuality, 0), 1)
        self.multipagePDF = multipagePDF
    }

    public static let `default` = ScanSettings()

    /// Adatta le impostazioni a ciò che lo scanner sa fare: sorgente e modo colore supportati,
    /// risoluzione più vicina tra quelle disponibili.
    public func adapted(to capabilities: ScannerCapabilities) -> ScanSettings {
        var copy = self
        if !capabilities.sources.contains(copy.source), let first = capabilities.sources.first {
            copy.source = first
        }
        if !capabilities.colorModes.contains(copy.colorMode), let first = capabilities.colorModes.first {
            copy.colorMode = first
        }
        if !capabilities.resolutions.isEmpty, !capabilities.resolutions.contains(copy.resolution) {
            copy.resolution = capabilities.resolutions.min { lhs, rhs in
                let dl = abs(lhs - copy.resolution), dr = abs(rhs - copy.resolution)
                return dl == dr ? lhs > rhs : dl < dr
            }!
        }
        if copy.source == .flatbed, !capabilities.flatbedPaperSizes.isEmpty,
           !capabilities.flatbedPaperSizes.contains(copy.paperSize) {
            copy.paperSize = capabilities.flatbedPaperSizes[0]
        }
        return copy
    }
}

/// Ciò che uno scanner dichiara di saper fare.
public struct ScannerCapabilities: Sendable, Hashable {
    public var sources: [ScanSource]
    public var colorModes: [ColorMode]
    public var resolutions: [Int]
    /// Formati accettati dal piano (vuoto = nessun limite noto).
    public var flatbedPaperSizes: [PaperSize]

    public init(
        sources: [ScanSource],
        colorModes: [ColorMode] = ColorMode.allCases,
        resolutions: [Int] = [100, 150, 200, 300, 600],
        flatbedPaperSizes: [PaperSize] = []
    ) {
        self.sources = sources
        self.colorModes = colorModes
        self.resolutions = resolutions.sorted()
        self.flatbedPaperSizes = flatbedPaperSizes
    }
}
