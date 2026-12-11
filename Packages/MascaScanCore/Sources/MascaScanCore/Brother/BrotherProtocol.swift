import Foundation

// Protocollo di scansione di rete Brother (TCP 54921), come lo parlano la MFC-9340CDW e i modelli
// della stessa generazione (MFC-9140CDN compresa, da verificare sul dispositivo).
//
// Descrizione ricavata da grk/brother-escl (MIT) e darsto/brother-scand (MIT): vedi THIRD_PARTY_NOTICES.md.
//
// Sessione (sempre sulla stessa connessione):
//   <- "+OK 200\r\n"                                         saluto
//   -> ESC "I\nR=<x>,<y>\nM=CGRAY\n" 0x80                    interrogazione
//   <- 0x00 <lunghezza u16 LE> "xres,yres,sorgente,larg_mm,larg_px,alt_mm,alt_px," 0x00
//      sorgente 2 = piano, 1 = ADF (carta caricata); con l'ADF l'altezza è 0 = "fino a fine foglio"
//   -> ESC "X\nR=..\nM=CGRAY\nC=JPEG\n...A=x1,y1,x2,y2\n..." 0x80    avvio scansione (y2 = 0 con l'ADF)
//   <- record fino a 0x80:
//        0x80                    fine del lavoro
//        0x82 + 9 byte           fine pagina
//        tipo, 07 00, pagina u16 LE, 84, righe u32 LE, lunghezza u16 LE, dati JPEG
//        altro byte ≥ 0x81       stato d'errore del dispositivo (codici da verificare)

/// Sorgente riportata dall'interrogazione.
public enum BrotherSource: Int, Sendable, Hashable {
    case feeder = 1
    case flatbed = 2
}

/// Geometria riportata dall'interrogazione (`I`).
public struct BrotherGeometry: Sendable, Hashable {
    public var xResolution: Int
    public var yResolution: Int
    public var source: BrotherSource
    public var widthMillimeters: Int
    public var widthPixels: Int
    public var heightMillimeters: Int
    /// 0 con l'ADF: la lunghezza del foglio non è nota in anticipo.
    public var heightPixels: Int

    public init(xResolution: Int, yResolution: Int, source: BrotherSource, widthMillimeters: Int,
                widthPixels: Int, heightMillimeters: Int, heightPixels: Int) {
        self.xResolution = xResolution
        self.yResolution = yResolution
        self.source = source
        self.widthMillimeters = widthMillimeters
        self.widthPixels = widthPixels
        self.heightMillimeters = heightMillimeters
        self.heightPixels = heightPixels
    }
}

/// Rettangolo in pixel alla risoluzione di scansione. Con l'ADF `height` è 0 ("fino a fine foglio").
public struct BrotherRegion: Sendable, Hashable {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// Una pagina ricevuta: JPEG così come arriva e righe realmente valide.
/// Con l'ADF l'intestazione JPEG dichiara un'altezza fittizia (11000 righe): vale `lines`.
public struct BrotherPageData: Sendable, Hashable {
    public var index: Int
    public var jpeg: Data
    public var lines: Int

    public init(index: Int, jpeg: Data, lines: Int) {
        self.index = index
        self.jpeg = jpeg
        self.lines = lines
    }
}

/// Un record della risposta alla scansione.
public enum BrotherRecord: Sendable, Hashable {
    /// Blocco di dati immagine. `lines` conta le righe consegnate finora nella pagina.
    case data(page: Int, lines: Int, payload: Data)
    case endOfPage
    case endOfJob
    /// Byte di stato d'errore del dispositivo.
    case status(UInt8)
}

/// Costanti, comandi e interpretazione delle risposte. Nessun I/O: tutto testabile a parte.
public enum BrotherProtocol {
    public static let port = 54921
    public static let resolutions: [Int] = [100, 150, 200, 300, 600]
    /// Solo le prime `floor(larghezza / 16) * 16` colonne di ogni riga sono immagine: si chiedono
    /// sempre larghezze multiple di 16.
    public static let widthAlignment = 16
    /// Lunghezza dell'intestazione di un record di dati, byte di tipo compreso.
    public static let dataHeaderLength = 12
    /// Byte che seguono `0x82` (fine pagina).
    public static let endOfPageTrailerLength = 9
    /// Limiti di sicurezza contro un dispositivo che manda dati senza fine (A4 a 600 DPI ≈ 20 MB).
    public static let maxPageBytes = 128 << 20
    public static let maxJobBytes = 1 << 30

    /// Risoluzione supportata più vicina (a parità, la più alta).
    public static func nearestResolution(_ requested: Int) -> Int {
        resolutions.min { lhs, rhs in
            let dl = abs(lhs - requested), dr = abs(rhs - requested)
            return dl == dr ? lhs > rhs : dl < dr
        }!
    }

    /// Comando generico: ESC, codice, righe `chiave=valore` terminate da `\n`, poi 0x80.
    public static func command(_ code: String, _ fields: [String]) -> Data {
        var data = Data([0x1B])
        data.append(contentsOf: Array((code + "\n" + fields.map { $0 + "\n" }.joined()).utf8))
        data.append(0x80)
        return data
    }

    /// Interrogazione della geometria alla risoluzione data.
    public static func queryCommand(resolution: Int) -> Data {
        command("I", ["R=\(resolution),\(resolution)", "M=CGRAY"])
    }

    /// Avvio della scansione: sempre a colori, JPEG. Con l'ADF la regione chiede `y1 = y2 = 0`.
    public static func scanCommand(resolution: Int, region: BrotherRegion, feeder: Bool) -> Data {
        let y1 = feeder ? 0 : region.y
        let y2 = feeder ? 0 : region.y + region.height
        return command("X", [
            "R=\(resolution),\(resolution)", "M=CGRAY", "C=JPEG", "J=MID", "B=50", "N=50",
            "A=\(region.x),\(y1),\(region.x + region.width),\(y2)",
            "S=NORMAL_SCAN", "P=0", "G=0", "L=128",
        ])
    }

    /// Interpreta il corpo della risposta all'interrogazione: il testo dopo `0x00 <lunghezza u16 LE>`
    /// (lo `0x00` finale e ciò che segue sono ignorati).
    public static func parseGeometry(_ body: Data) throws(ScanError) -> BrotherGeometry {
        let text = String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)
        let fields = text.split(separator: ",", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let numbers = fields.compactMap { Int($0) }
        guard numbers.count >= 7, numbers.count == fields.count else {
            throw .protocolViolation("geometria illeggibile: \"\(text)\"")
        }
        guard let source = BrotherSource(rawValue: numbers[2]) else {
            throw .protocolViolation("sorgente sconosciuta \(numbers[2]) nella geometria \"\(text)\"")
        }
        guard numbers[0] > 0, numbers[1] > 0, numbers[4] >= widthAlignment, numbers[6] >= 0 else {
            throw .protocolViolation("geometria non valida: \"\(text)\"")
        }
        guard source == .feeder || numbers[6] > 0 else {
            throw .protocolViolation("il piano riporta altezza zero: \"\(text)\"")
        }
        return BrotherGeometry(
            xResolution: numbers[0], yResolution: numbers[1], source: source,
            widthMillimeters: numbers[3], widthPixels: numbers[4],
            heightMillimeters: numbers[5], heightPixels: numbers[6]
        )
    }

    /// Regione per il formato carta, ancorata all'angolo in alto a sinistra e limitata all'area utile.
    /// La larghezza è arrotondata per difetto a un multiplo di 16. Con l'ADF l'altezza è 0.
    /// Nota: il piano della MFC-9340CDW è lungo 291 mm, quindi l'A4 (297 mm) viene troncato all'area utile.
    public static func region(for paper: PaperSize, geometry: BrotherGeometry) -> BrotherRegion {
        let mm = paper.millimeters
        let wantedWidth = Int((mm.width / 25.4 * Double(geometry.xResolution)).rounded())
        var width = min(wantedWidth, geometry.widthPixels)
        width -= width % widthAlignment
        width = max(width, widthAlignment)
        guard geometry.source == .flatbed else {
            return BrotherRegion(x: 0, y: 0, width: width, height: 0)
        }
        let wantedHeight = Int((mm.height / 25.4 * Double(geometry.yResolution)).rounded())
        let height = max(1, min(wantedHeight, geometry.heightPixels))
        return BrotherRegion(x: 0, y: 0, width: width, height: height)
    }

    /// Saluto all'apertura della connessione: `+OK…` va bene, `-NG…` vuol dire occupato.
    public static func checkGreeting(_ line: String) throws(ScanError) {
        if line.hasPrefix("+OK") { return }
        if line.hasPrefix("-NG") { throw .busy }
        throw .protocolViolation("saluto inatteso: \"\(line)\"")
    }

    /// Traduce un byte di stato del dispositivo in errore.
    /// Mappatura provvisoria, da confermare sulla MFC-9140CDN: 0xC2 ADF vuoto, 0xC3 inceppamento,
    /// 0xC4 coperchio aperto; gli altri diventano `protocolViolation` con il codice.
    public static func error(forStatus code: UInt8) -> ScanError {
        switch code {
        case 0xC2: .feederEmpty
        case 0xC3: .paperJam
        case 0xC4: .coverOpen
        default: .protocolViolation(String(format: "lo scanner ha risposto con lo stato 0x%02X", code))
        }
    }
}

extension BrotherProtocol {
    /// Codifica un record di dati (usato dai test e dal server finto).
    public static func encodeDataRecord(type: UInt8 = 0x64, page: Int, lines: Int, payload: Data) -> Data {
        precondition(type < 0x80 && payload.count <= 0xFFFF)
        var out = Data([type, 0x07, 0x00, UInt8(page & 0xFF), UInt8(page >> 8 & 0xFF), 0x84,
                        UInt8(lines & 0xFF), UInt8(lines >> 8 & 0xFF), UInt8(lines >> 16 & 0xFF), UInt8(lines >> 24 & 0xFF),
                        UInt8(payload.count & 0xFF), UInt8(payload.count >> 8 & 0xFF)])
        out.append(payload)
        return out
    }

    /// Interpreta l'intestazione di un record di dati (12 byte, tipo compreso): pagina, righe, lunghezza.
    public static func parseDataHeader(_ header: Data) -> (page: Int, lines: Int, length: Int) {
        let h = [UInt8](header)
        precondition(h.count >= dataHeaderLength)
        let page = Int(h[3]) | Int(h[4]) << 8
        let lines = Int(h[6]) | Int(h[7]) << 8 | Int(h[8]) << 16 | Int(h[9]) << 24
        let length = Int(h[10]) | Int(h[11]) << 8
        return (page, lines, length)
    }
}
