import Foundation

/// Modi colore eSCL (`scan:ColorMode`).
public enum ESCLColorMode: String, Sendable, Hashable, CaseIterable {
    case blackAndWhite1 = "BlackAndWhite1"
    case grayscale8 = "Grayscale8"
    case grayscale16 = "Grayscale16"
    case rgb24 = "RGB24"
    case rgb48 = "RGB48"

    /// Riconosce il nome senza distinzione tra maiuscole e minuscole.
    init?(eSCLName: String) {
        let trimmed = eSCLName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let match = Self.allCases.first(where: { $0.rawValue.caseInsensitiveCompare(trimmed) == .orderedSame }) else {
            return nil
        }
        self = match
    }

    /// Modo dell'app corrispondente.
    public var appColorMode: ColorMode {
        switch self {
        case .blackAndWhite1: .blackAndWhite
        case .grayscale8, .grayscale16: .grayscale
        case .rgb24, .rgb48: .color
        }
    }
}

/// Un `scan:SettingProfile` di una sorgente.
public struct ESCLSettingProfile: Sendable, Hashable {
    public var colorModes: [ESCLColorMode]
    /// Valori di `pwg:DocumentFormat` (tipi MIME, in minuscolo).
    public var documentFormats: [String]
    /// Valori di `scan:DocumentFormatExt` (tipi MIME, in minuscolo).
    public var documentFormatsExt: [String]
    /// Risoluzioni in DPI, già ridotte ai valori tipici se lo scanner dichiara un intervallo.
    public var resolutions: [Int]

    public init(colorModes: [ESCLColorMode] = [], documentFormats: [String] = [], documentFormatsExt: [String] = [], resolutions: [Int] = []) {
        self.colorModes = colorModes
        self.documentFormats = documentFormats
        self.documentFormatsExt = documentFormatsExt
        self.resolutions = resolutions
    }
}

/// Capacità di una sorgente (piano, alimentatore fronte, alimentatore fronte-retro).
/// Le misure sono in 1/300 di pollice.
public struct ESCLInputCaps: Sendable, Hashable {
    public var minWidth: Int?
    public var maxWidth: Int?
    public var minHeight: Int?
    public var maxHeight: Int?
    public var profiles: [ESCLSettingProfile]

    public init(minWidth: Int? = nil, maxWidth: Int? = nil, minHeight: Int? = nil, maxHeight: Int? = nil, profiles: [ESCLSettingProfile] = []) {
        self.minWidth = minWidth
        self.maxWidth = maxWidth
        self.minHeight = minHeight
        self.maxHeight = maxHeight
        self.profiles = profiles
    }

    /// Modi colore di tutti i profili, senza doppioni, nell'ordine in cui compaiono.
    public var colorModes: [ESCLColorMode] { Self.unique(profiles.flatMap(\.colorModes)) }

    /// Formati di tutti i profili (DocumentFormat e DocumentFormatExt insieme), senza doppioni.
    public var documentFormats: [String] {
        Self.unique(profiles.flatMap { $0.documentFormats + $0.documentFormatsExt })
    }

    /// Vero se almeno un profilo dichiara `scan:DocumentFormatExt`.
    public var declaresDocumentFormatExt: Bool { profiles.contains { !$0.documentFormatsExt.isEmpty } }

    /// Risoluzioni di tutti i profili, ordinate e senza doppioni.
    public var resolutions: [Int] { Array(Set(profiles.flatMap(\.resolutions))).sorted() }

    private static func unique<T: Hashable>(_ values: [T]) -> [T] {
        var seen = Set<T>()
        return values.filter { seen.insert($0).inserted }
    }
}

/// Contenuto di `scan:ScannerCapabilities`.
public struct ESCLCapabilities: Sendable, Hashable {
    /// Valori tipici a cui si riduce un `ResolutionRange`.
    public static let typicalResolutions = [75, 100, 150, 200, 300, 400, 600, 1200]
    /// Tolleranza nel confronto tra formato carta e misure del piano.
    static let sizeTolerance = 0.02

    public var version: String?
    public var makeAndModel: String?
    public var serialNumber: String?
    public var uuid: String?
    public var platen: ESCLInputCaps?
    public var adfSimplex: ESCLInputCaps?
    public var adfDuplex: ESCLInputCaps?

    public init(
        version: String? = nil,
        makeAndModel: String? = nil,
        serialNumber: String? = nil,
        uuid: String? = nil,
        platen: ESCLInputCaps? = nil,
        adfSimplex: ESCLInputCaps? = nil,
        adfDuplex: ESCLInputCaps? = nil
    ) {
        self.version = version
        self.makeAndModel = makeAndModel
        self.serialNumber = serialNumber
        self.uuid = uuid
        self.platen = platen
        self.adfSimplex = adfSimplex
        self.adfDuplex = adfDuplex
    }

    /// Analizza la risposta a `GET ScannerCapabilities`. XML non leggibile → `.protocolViolation`.
    public init(xml data: Data) throws(ScanError) {
        let root = try ESCLXML.parse(data, what: "capacità dello scanner")
        guard root.name.caseInsensitiveCompare("ScannerCapabilities") == .orderedSame
            || root.firstDescendant("ScannerCapabilities") != nil
            || root.firstDescendant("Platen") != nil || root.firstDescendant("Adf") != nil else {
            throw .protocolViolation("capacità dello scanner: documento di tipo «\(root.name)» invece di ScannerCapabilities")
        }
        let caps = root.name.caseInsensitiveCompare("ScannerCapabilities") == .orderedSame
            ? root : (root.firstDescendant("ScannerCapabilities") ?? root)
        self.version = caps.childValue("Version")
        self.makeAndModel = caps.childValue("MakeAndModel")
        self.serialNumber = caps.childValue("SerialNumber")
        self.uuid = caps.childValue("UUID")
        if let platen = caps.child("Platen") {
            self.platen = (platen.child("PlatenInputCaps") ?? platen.firstDescendant("PlatenInputCaps")).map(Self.inputCaps)
        }
        if let adf = caps.child("Adf") {
            self.adfSimplex = (adf.child("AdfSimplexInputCaps") ?? adf.firstDescendant("AdfSimplexInputCaps")).map(Self.inputCaps)
            self.adfDuplex = (adf.child("AdfDuplexInputCaps") ?? adf.firstDescendant("AdfDuplexInputCaps")).map(Self.inputCaps)
        }
    }

    /// Capacità della sorgente scelta: per l'alimentatore quelle fronte, altrimenti quelle fronte-retro.
    public func inputCaps(for source: ScanSource) -> ESCLInputCaps? {
        switch source {
        case .flatbed: platen
        case .feeder: adfSimplex ?? adfDuplex
        }
    }

    /// Conversione verso il modello comune dell'app.
    ///
    /// I modi colore comprendono anche quelli che l'app ricava da sé: con il colore si possono dare
    /// grigi e bianco e nero, con i grigi anche il bianco e nero.
    public var scannerCapabilities: ScannerCapabilities {
        var sources: [ScanSource] = []
        if platen != nil { sources.append(.flatbed) }
        if adfSimplex != nil || adfDuplex != nil { sources.append(.feeder) }
        let all = [platen, adfSimplex, adfDuplex].compactMap { $0 }
        let declared = Set(all.flatMap(\.colorModes).map(\.appColorMode))
        var modes: [ColorMode] = []
        if declared.contains(.color) {
            modes = ColorMode.allCases
        } else if declared.contains(.grayscale) {
            modes = [.grayscale, .blackAndWhite]
        } else if declared.contains(.blackAndWhite) {
            modes = [.blackAndWhite]
        } else {
            // Nessun modo dichiarato: si assume il colore (lo scanner userà il suo predefinito).
            modes = ColorMode.allCases
        }
        let resolutions = Array(Set(all.flatMap(\.resolutions))).sorted()
        return ScannerCapabilities(
            sources: sources,
            colorModes: modes,
            resolutions: resolutions.isEmpty ? [75, 100, 150, 200, 300, 600] : resolutions,
            flatbedPaperSizes: platen.map(Self.paperSizes(fitting:)) ?? []
        )
    }

    /// Formati carta che stanno nel piano, con il 2% di tolleranza. Senza misure: nessun limite noto.
    static func paperSizes(fitting caps: ESCLInputCaps) -> [PaperSize] {
        guard let maxWidth = caps.maxWidth, let maxHeight = caps.maxHeight, maxWidth > 0, maxHeight > 0 else { return [] }
        return PaperSize.allCases.filter { size in
            let pixels = size.pixels(atDPI: 300)
            return Double(pixels.width) <= Double(maxWidth) * (1 + sizeTolerance)
                && Double(pixels.height) <= Double(maxHeight) * (1 + sizeTolerance)
        }
    }

    // MARK: Parsing delle sorgenti

    private static func inputCaps(_ node: ESCLXMLNode) -> ESCLInputCaps {
        var caps = ESCLInputCaps(
            minWidth: node.child("MinWidth")?.intValue,
            maxWidth: node.child("MaxWidth")?.intValue,
            minHeight: node.child("MinHeight")?.intValue,
            maxHeight: node.child("MaxHeight")?.intValue
        )
        // I profili stanno di solito in SettingProfiles/SettingProfile; si cercano ovunque per tolleranza.
        caps.profiles = node.descendants("SettingProfile").map(profile)
        if caps.profiles.isEmpty, node.firstDescendant("ColorMode") != nil || node.firstDescendant("DiscreteResolution") != nil {
            // Firmware che mette modi e risoluzioni direttamente nella sorgente, senza profili.
            caps.profiles = [profile(node)]
        }
        return caps
    }

    private static func profile(_ node: ESCLXMLNode) -> ESCLSettingProfile {
        var profile = ESCLSettingProfile()
        profile.colorModes = node.descendants("ColorMode").compactMap { ESCLColorMode(eSCLName: $0.value) }
        profile.documentFormats = node.descendants("DocumentFormat").map { $0.value.lowercased() }.filter { !$0.isEmpty }
        profile.documentFormatsExt = node.descendants("DocumentFormatExt").map { $0.value.lowercased() }.filter { !$0.isEmpty }
        var resolutions: [Int] = []
        for discrete in node.descendants("DiscreteResolution") {
            let x = discrete.child("XResolution")?.intValue
            let y = discrete.child("YResolution")?.intValue
            if let value = x ?? y, value > 0 { resolutions.append(value) }
        }
        for range in node.descendants("ResolutionRange") {
            resolutions.append(contentsOf: rangeValues(range))
        }
        profile.resolutions = Array(Set(resolutions)).sorted()
        return profile
    }

    /// Riduce un `ResolutionRange` ai valori tipici compresi tra Min e Max (e compatibili con Step).
    /// Accetta sia la forma con `XResolutionRange` sia Min/Max/Step diretti.
    private static func rangeValues(_ range: ESCLXMLNode) -> [Int] {
        let source = range.child("XResolutionRange") ?? range
        guard let min = source.child("Min")?.intValue, let max = source.child("Max")?.intValue, min > 0, max >= min else {
            return []
        }
        let step = source.child("Step")?.intValue ?? 1
        let values = typicalResolutions.filter { value in
            value >= min && value <= max && (step <= 1 || (value - min) % step == 0)
        }
        return values.isEmpty ? Array(Set([min, max])).sorted() : values
    }
}
