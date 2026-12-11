import Foundation

/// Richiesta di scansione eSCL (`scan:ScanSettings`), già adattata a ciò che la sorgente scelta sa fare.
public struct ESCLScanRequest: Sendable, Hashable {
    public static let scanNamespace = "http://schemas.hp.com/imaging/escl/2011/05/03"
    public static let pwgNamespace = "http://www.pwg.org/schemas/2010/12/sm"
    public static let fallbackVersion = "2.0"

    public var version: String
    public var source: ScanSource
    public var colorMode: ESCLColorMode
    public var resolution: Int
    /// Tipo MIME richiesto (`image/jpeg`, `image/png`, `image/tiff`).
    public var documentFormat: String
    /// Vero se lo scanner dichiara `scan:DocumentFormatExt`: allora si manda anche quello.
    public var includeDocumentFormatExt: Bool
    /// Regione in 1/300 di pollice, con offset 0.
    public var width: Int
    public var height: Int

    public init(
        version: String = ESCLScanRequest.fallbackVersion,
        source: ScanSource,
        colorMode: ESCLColorMode,
        resolution: Int,
        documentFormat: String,
        includeDocumentFormatExt: Bool,
        width: Int,
        height: Int
    ) {
        self.version = version
        self.source = source
        self.colorMode = colorMode
        self.resolution = resolution
        self.documentFormat = documentFormat
        self.includeDocumentFormatExt = includeDocumentFormatExt
        self.width = width
        self.height = height
    }

    /// Adatta le impostazioni dell'utente alla sorgente scelta.
    ///
    /// - Risoluzione: la più vicina tra quelle di quella sorgente (a parità, la più alta).
    /// - Modo colore: se manca, si passa a un modo più ricco perché l'app converte da sé
    ///   (bianco e nero → grigi → colore; grigi → colore; colore → grigi se manca RGB24).
    ///   Il bianco e nero a 1 bit non si chiede in JPEG, che non lo prevede: si chiedono i grigi.
    /// - Formato: `image/jpeg` se dichiarato o se l'elenco è vuoto, poi `image/png`, poi `image/tiff`;
    ///   solo PDF → `.unsupportedSetting` (il PDF lo compone l'app dalle immagini).
    /// - Regione: il formato carta in 1/300 di pollice, limitato tra Min* e Max* della sorgente.
    public init(settings: ScanSettings, capabilities: ESCLCapabilities) throws(ScanError) {
        guard let caps = capabilities.inputCaps(for: settings.source) else {
            switch settings.source {
            case .feeder: throw .unsupportedSetting("questo scanner non ha l'alimentatore automatico dei fogli")
            case .flatbed: throw .unsupportedSetting("questo scanner non ha il piano di scansione")
            }
        }
        let version = capabilities.version?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.version = version.isEmpty ? Self.fallbackVersion : version
        self.source = settings.source

        // Formato.
        let formats = caps.documentFormats
        let format: String
        if formats.isEmpty || formats.contains("image/jpeg") || formats.contains("image/jpg") {
            format = "image/jpeg"
        } else if formats.contains("image/png") {
            format = "image/png"
        } else if formats.contains("image/tiff") {
            format = "image/tiff"
        } else if formats.allSatisfy({ $0.contains("pdf") }) {
            throw .unsupportedSetting("lo scanner consegna solo PDF tramite AirScan, mentre servono immagini JPEG o PNG")
        } else {
            format = "image/png"
        }
        self.documentFormat = format
        self.includeDocumentFormatExt = caps.declaresDocumentFormatExt

        // Modo colore.
        self.colorMode = Self.colorMode(for: settings.colorMode, available: caps.colorModes, format: format)

        // Risoluzione.
        let resolutions = caps.resolutions
        if resolutions.isEmpty || resolutions.contains(settings.resolution) {
            self.resolution = settings.resolution
        } else {
            let wanted = settings.resolution
            self.resolution = resolutions.min { lhs, rhs in
                let dl = abs(lhs - wanted), dr = abs(rhs - wanted)
                return dl == dr ? lhs > rhs : dl < dr
            } ?? wanted
        }

        // Regione.
        let pixels = settings.paperSize.pixels(atDPI: 300)
        self.width = Self.clamp(pixels.width, min: caps.minWidth, max: caps.maxWidth)
        self.height = Self.clamp(pixels.height, min: caps.minHeight, max: caps.maxHeight)
    }

    /// Modo colore eSCL da chiedere per il modo dell'app, con ripiego verso un modo più ricco.
    static func colorMode(for wanted: ColorMode, available: [ESCLColorMode], format: String) -> ESCLColorMode {
        let bitonalAllowed = format != "image/jpeg"
        let preferences: [ESCLColorMode]
        switch wanted {
        case .blackAndWhite:
            preferences = (bitonalAllowed ? [.blackAndWhite1] : []) + [.grayscale8, .rgb24, .grayscale16, .rgb48, .blackAndWhite1]
        case .grayscale:
            preferences = [.grayscale8, .rgb24, .grayscale16, .rgb48, .blackAndWhite1]
        case .color:
            preferences = [.rgb24, .grayscale8, .rgb48, .grayscale16, .blackAndWhite1]
        }
        if available.isEmpty {
            // Nessun modo dichiarato: si chiede il modo a 8 bit corrispondente.
            return wanted == .color ? .rgb24 : .grayscale8
        }
        return preferences.first { available.contains($0) } ?? available[0]
    }

    private static func clamp(_ value: Int, min lower: Int?, max upper: Int?) -> Int {
        var result = value
        if let upper, upper > 0 { result = Swift.min(result, upper) }
        if let lower, lower > 0 { result = Swift.max(result, lower) }
        return result
    }

    /// Modo dell'app effettivamente acquisito.
    public var acquiredColorMode: ColorMode { colorMode.appColorMode }

    /// Documento XML da inviare con `POST ScanJobs`.
    ///
    /// Ordine degli elementi come quello di sane-airscan, collaudato su molti firmware HP:
    /// Version, ScanRegions (ContentRegionUnits, XOffset, YOffset, Width, Height), InputSource,
    /// ColorMode, DocumentFormat, DocumentFormatExt, XResolution, YResolution, Duplex (solo alimentatore).
    ///
    /// La variante minima (`minimal: true`), usata se lo scanner rifiuta la prima richiesta, toglie
    /// gli elementi facoltativi: regione (lo scanner usa l'area intera), DocumentFormatExt e Duplex.
    public func xml(minimal: Bool = false) -> Data {
        var lines: [String] = []
        lines.append(#"<?xml version="1.0" encoding="UTF-8"?>"#)
        lines.append(#"<scan:ScanSettings xmlns:scan="\#(Self.scanNamespace)" xmlns:pwg="\#(Self.pwgNamespace)">"#)
        lines.append("  <pwg:Version>\(ESCLXML.escape(version))</pwg:Version>")
        if !minimal {
            lines.append("  <pwg:ScanRegions>")
            lines.append("    <pwg:ScanRegion>")
            lines.append("      <pwg:ContentRegionUnits>escl:ThreeHundredthsOfInches</pwg:ContentRegionUnits>")
            lines.append("      <pwg:XOffset>0</pwg:XOffset>")
            lines.append("      <pwg:YOffset>0</pwg:YOffset>")
            lines.append("      <pwg:Width>\(width)</pwg:Width>")
            lines.append("      <pwg:Height>\(height)</pwg:Height>")
            lines.append("    </pwg:ScanRegion>")
            lines.append("  </pwg:ScanRegions>")
        }
        lines.append("  <pwg:InputSource>\(source == .feeder ? "Feeder" : "Platen")</pwg:InputSource>")
        lines.append("  <scan:ColorMode>\(colorMode.rawValue)</scan:ColorMode>")
        lines.append("  <pwg:DocumentFormat>\(ESCLXML.escape(documentFormat))</pwg:DocumentFormat>")
        if !minimal, includeDocumentFormatExt {
            lines.append("  <scan:DocumentFormatExt>\(ESCLXML.escape(documentFormat))</scan:DocumentFormatExt>")
        }
        lines.append("  <scan:XResolution>\(resolution)</scan:XResolution>")
        lines.append("  <scan:YResolution>\(resolution)</scan:YResolution>")
        if !minimal, source == .feeder {
            lines.append("  <scan:Duplex>false</scan:Duplex>")
        }
        lines.append("</scan:ScanSettings>")
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    /// Descrizione breve per il registro diagnostico.
    public var summary: String {
        "\(source == .feeder ? "Feeder" : "Platen"), \(colorMode.rawValue), \(resolution) DPI, \(documentFormat), regione \(width)×\(height) (1/300 di pollice), versione \(version)"
    }
}
