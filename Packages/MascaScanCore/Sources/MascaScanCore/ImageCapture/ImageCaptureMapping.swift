import Foundation

/// Logica pura del motore ImageCaptureCore: niente framework Apple, così si prova anche su Linux.
/// Il motore vero (`ImageCaptureScanEngine`, solo macOS) la usa per tradurre valori ed errori.
public enum ImageCaptureMapping {

    // MARK: Identità del dispositivo

    /// Chiave usata come `ScannerID` e `physicalKey`: `ica:<uuid>` se c'è, altrimenti `ica:<nome>`.
    public static func deviceKey(name: String?, uuid: String?) -> String {
        if let uuid = uuid?.trimmingCharacters(in: .whitespacesAndNewlines), !uuid.isEmpty {
            return "ica:\(uuid)"
        }
        let cleanName = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return "ica:\(cleanName.isEmpty ? "scanner" : cleanName)"
    }

    /// Candidati per unire la voce ImageCaptureCore con quella eSCL dello stesso scanner.
    /// - `names`: il nome così com'è e, se diverso, ripulito da suffissi tra parentesi quadre o tonde
    ///   (per esempio «HP ENVY 6000 series [3C4B5A]» → «HP ENVY 6000 series»). Senza duplicati,
    ///   senza voci vuote, nell'ordine: originale, poi ripulito.
    /// - `uuid`: l'UUID in minuscolo senza graffe né spazi, `nil` se vuoto.
    public static func aliasCandidates(name: String, uuid: String?) -> (names: [String], uuid: String?) {
        var names: [String] = []
        func add(_ candidate: String) {
            let collapsed = collapseSpaces(candidate)
            guard !collapsed.isEmpty, !names.contains(collapsed) else { return }
            names.append(collapsed)
        }
        add(name)
        add(strippingBracketSuffixes(name))

        var cleanUUID: String?
        if let uuid {
            let trimmed = uuid
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "{}"))
                .lowercased()
            if trimmed.hasPrefix("urn:uuid:") {
                cleanUUID = String(trimmed.dropFirst("urn:uuid:".count))
            } else {
                cleanUUID = trimmed
            }
            if cleanUUID?.isEmpty == true { cleanUUID = nil }
        }
        return (names, cleanUUID)
    }

    /// Toglie dalla fine del nome tutti i gruppi `[...]` e `(...)`, anche più di uno di seguito.
    static func strippingBracketSuffixes(_ name: String) -> String {
        var result = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = result.last, last == "]" || last == ")" {
            let open: Character = last == "]" ? "[" : "("
            guard let openIndex = result.lastIndex(of: open) else { break }
            let stripped = String(result[..<openIndex]).trimmingCharacters(in: .whitespacesAndNewlines)
            // Se il nome è solo il gruppo tra parentesi, lo si lascia com'è.
            guard !stripped.isEmpty else { break }
            result = stripped
        }
        return result
    }

    static func collapseSpaces(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    // MARK: Unità funzionali

    /// Valori grezzi di `ICScannerFunctionalUnitType`.
    public enum FunctionalUnitRaw {
        public static let flatbed: UInt = 0
        public static let positiveTransparency: UInt = 1
        public static let negativeTransparency: UInt = 2
        public static let documentFeeder: UInt = 3
    }

    /// Sorgenti offerte all'utente a partire dalle unità che lo scanner dichiara.
    /// Se non si riconosce nulla si torna al piano, che è il caso più comune.
    public static func sources(fromUnitTypes types: [UInt]) -> [ScanSource] {
        var result: [ScanSource] = []
        if types.contains(FunctionalUnitRaw.flatbed) { result.append(.flatbed) }
        if types.contains(FunctionalUnitRaw.documentFeeder) { result.append(.feeder) }
        return result.isEmpty ? [.flatbed] : result
    }

    /// Valore grezzo dell'unità da selezionare per la sorgente richiesta.
    public static func unitType(for source: ScanSource) -> UInt {
        switch source {
        case .flatbed: FunctionalUnitRaw.flatbed
        case .feeder: FunctionalUnitRaw.documentFeeder
        }
    }

    // MARK: Risoluzioni

    /// Risoluzioni proposte quando lo scanner non dice nulla di utile.
    public static let fallbackResolutions = [150, 300, 600]

    /// Valori «standard» da proporre all'utente.
    static let standardResolutions = [75, 100, 150, 200, 300, 600, 1200]

    /// Risoluzioni da proporre: quelle standard presenti tra le supportate, più le preferite dallo
    /// scanner (se ragionevoli). Senza informazioni: `fallbackResolutions`.
    public static func resolutionChoices(supported: [Int], preferred: [Int]) -> [Int] {
        let supportedSet = Set(supported.filter { $0 > 0 })
        var choices = Set(standardResolutions.filter { supportedSet.contains($0) })
        for value in preferred where value >= 50 && value <= 1200 {
            choices.insert(value)
        }
        if choices.isEmpty {
            // Lo scanner dichiara solo valori fuori dalla lista standard: si prendono quelli
            // ragionevoli, al massimo una decina.
            let reasonable = supportedSet.filter { $0 >= 50 && $0 <= 1200 }.sorted()
            if reasonable.count <= 10 { choices = Set(reasonable) }
        }
        return choices.isEmpty ? fallbackResolutions : choices.sorted()
    }

    /// Risoluzione più vicina tra le supportate; a parità di distanza vince la più alta.
    /// Senza valori supportati restituisce quella richiesta.
    public static func nearestResolution(_ requested: Int, supported: [Int]) -> Int {
        let valid = supported.filter { $0 > 0 }
        guard !valid.isEmpty else { return requested }
        var best = valid[0]
        for value in valid.dropFirst() {
            let d = abs(value - requested), bestD = abs(best - requested)
            if d < bestD || (d == bestD && value > best) { best = value }
        }
        return best
    }

    // MARK: Tipo di pixel

    /// Valori grezzi di `ICScannerPixelDataType` e `ICScannerBitDepth` da impostare.
    public struct PixelSetting: Sendable, Hashable {
        public let pixelDataTypeRaw: UInt
        public let bitDepthRaw: UInt
    }

    /// Colori → RGB 8 bit; grigi e bianco e nero → grigi 8 bit (il bianco e nero lo ricava l'app).
    public static func pixelSetting(for mode: ColorMode) -> PixelSetting {
        switch mode {
        case .color: PixelSetting(pixelDataTypeRaw: 2, bitDepthRaw: 8)
        case .grayscale, .blackAndWhite: PixelSetting(pixelDataTypeRaw: 1, bitDepthRaw: 8)
        }
    }

    // MARK: Area di scansione

    /// Unità di misura di `ICScannerMeasurementUnit` (valori grezzi 0…5).
    public enum MeasurementUnit: UInt, Sendable {
        case inches = 0
        case centimeters = 1
        case picas = 2
        case points = 3
        case twips = 4
        case pixels = 5

        /// Millimetri per unità; per i pixel serve la risoluzione.
        func millimetersPerUnit(resolution: Int) -> Double? {
            switch self {
            case .inches: 25.4
            case .centimeters: 10
            case .picas: 25.4 / 6
            case .points: 25.4 / 72
            case .twips: 25.4 / 1440
            case .pixels: resolution > 0 ? 25.4 / Double(resolution) : nil
            }
        }
    }

    /// Converte un valore nell'unità dello scanner in millimetri. `nil` se l'unità è ignota.
    public static func millimeters(_ value: Double, unitRaw: UInt, resolution: Int) -> Double? {
        guard let unit = MeasurementUnit(rawValue: unitRaw),
              let factor = unit.millimetersPerUnit(resolution: resolution) else { return nil }
        return value * factor
    }

    /// Converte millimetri nell'unità dello scanner. `nil` se l'unità è ignota.
    public static func fromMillimeters(_ mm: Double, unitRaw: UInt, resolution: Int) -> Double? {
        guard let unit = MeasurementUnit(rawValue: unitRaw),
              let factor = unit.millimetersPerUnit(resolution: resolution), factor > 0 else { return nil }
        return mm / factor
    }

    /// Area da acquisire in millimetri (origine in alto a sinistra): il formato carta, limitato alle
    /// dimensioni fisiche dell'unità quando sono note e sensate.
    public static func scanAreaMillimeters(
        paper: PaperSize,
        physicalWidthMM: Double?,
        physicalHeightMM: Double?
    ) -> (width: Double, height: Double) {
        let mm = paper.millimeters
        var width = mm.width, height = mm.height
        if let w = physicalWidthMM, w.isFinite, w > 10 { width = min(width, w) }
        if let h = physicalHeightMM, h.isFinite, h > 10 { height = min(height, h) }
        return (width, height)
    }

    /// Formati carta che entrano nell'unità fisica (tolleranza di 3 mm). Vuoto se le dimensioni
    /// fisiche non sono note: nessun limite.
    public static func paperSizesFitting(widthMM: Double?, heightMM: Double?) -> [PaperSize] {
        guard let widthMM, let heightMM, widthMM.isFinite, heightMM.isFinite, widthMM > 10, heightMM > 10 else {
            return []
        }
        let tolerance = 3.0
        return PaperSize.allCases.filter { size in
            let mm = size.millimeters
            return mm.width <= widthMM + tolerance && mm.height <= heightMM + tolerance
        }
    }

    /// Valori grezzi di `ICScannerDocumentType` per l'alimentatore (0 = predefinito).
    public static func documentTypeRaw(for paper: PaperSize) -> UInt {
        switch paper {
        case .a4: 1
        case .letter: 3
        case .legal: 4
        case .a5: 5
        }
    }

    // MARK: Riconoscimento dei file ricevuti

    /// Riconosce il formato dai primi byte: JPEG, PNG o TIFF. `nil` se sconosciuto.
    public static func imageType(of data: Data) -> EncodedImageType? {
        let bytes = [UInt8](data.prefix(8))
        if bytes.count >= 3, bytes[0] == 0xFF, bytes[1] == 0xD8, bytes[2] == 0xFF { return .jpeg }
        if bytes.count >= 8, bytes == [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] { return .png }
        if bytes.count >= 4 {
            let head = Array(bytes[0..<4])
            if head == [0x49, 0x49, 0x2A, 0x00] || head == [0x4D, 0x4D, 0x00, 0x2A] { return .tiff }
        }
        return nil
    }

    // MARK: Errori

    /// Codici di `ICReturnCode` (e dei vecchi codici ICA) che servono alla traduzione.
    public enum ReturnCode {
        public static let communicationError = -9900
        public static let deviceNotFound = -9901
        public static let deviceNotOpen = -9902
        public static let deviceAlreadyOpen = -9914
        public static let invalidSession = -9921
        public static let communicationTimedOut = -9923
        public static let scanOperationCanceled = -9924
        public static let scannerInUseByLocalUser = -9925
        public static let scannerInUseByRemoteUser = -9926
        public static let deviceFailedToOpenSession = -9927
        public static let downloadCanceled = -9937
        public static let deviceIsBusyEnumerating = -9954
        public static let sessionNotOpened = -9958
    }

    /// Traduce un errore qualsiasi ricevuto da ImageCaptureCore (di solito un `NSError`).
    public static func scanError(from error: any Error) -> ScanError {
        if let scanError = error as? ScanError { return scanError }
        let nsError = error as NSError
        return scanError(code: nsError.code, domain: nsError.domain, description: nsError.localizedDescription)
    }

    /// Traduce un errore di ImageCaptureCore (codice numerico, dominio e testo) in `ScanError`.
    /// Prima i codici dal significato preciso, poi il testo (inceppamento, coperchio, carta, occupato,
    /// irraggiungibile), poi i codici generici di sessione; il resto diventa `.io` con il testo.
    public static func scanError(code: Int, domain: String? = nil, description: String) -> ScanError {
        switch code {
        case ReturnCode.scannerInUseByLocalUser, ReturnCode.scannerInUseByRemoteUser,
             ReturnCode.deviceAlreadyOpen, ReturnCode.deviceIsBusyEnumerating:
            return .busy
        case ReturnCode.communicationTimedOut:
            return .timeout
        case ReturnCode.scanOperationCanceled, ReturnCode.downloadCanceled:
            return .cancelled
        default:
            break
        }

        let text = description.lowercased()
        func has(_ needles: [String]) -> Bool { needles.contains { text.contains($0) } }

        if has(["jam", "inceppat", "misfeed", "paper stuck", "carta bloccata"]) { return .paperJam }
        if has(["cover open", "cover is open", "lid open", "lid is open", "door open", "door is open",
                "coperchio", "sportello aperto", "open cover"]) { return .coverOpen }
        if has(["no paper", "out of paper", "paper empty", "paper out", "feeder empty", "feeder is empty",
                "no document", "no media", "no more pages", "adf empty", "load paper",
                "senza carta", "alimentatore vuoto", "carta esaurita", "manca la carta", "nessun foglio",
                "nessun documento", "caricare la carta", "inserire la carta"]) { return .feederEmpty }
        if has(["busy", "in use", "occupat", "in uso"]) { return .busy }

        switch code {
        case ReturnCode.communicationError, ReturnCode.deviceNotFound, ReturnCode.deviceNotOpen,
             ReturnCode.invalidSession, ReturnCode.deviceFailedToOpenSession, ReturnCode.sessionNotOpened:
            return .unreachable(description.isEmpty ? "codice \(code)" : description)
        default:
            break
        }
        if has(["not found", "disconnected", "offline", "unavailable", "not available", "no longer available",
                "session not open", "not connected", "non disponibile", "non trovato", "scollegat",
                "sessione non aperta", "non connesso"]) {
            return .unreachable(description)
        }

        let detail = description.isEmpty ? "errore di Image Capture" : description
        return .io(code == 0 ? detail : "\(detail) (codice \(code))")
    }
}
