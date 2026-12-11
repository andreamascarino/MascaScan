import Foundation
import MascaScanCore

/// File salvati durante la scansione. La callback `onPage` è `@Sendable`, quindi serve un contenitore protetto.
final class Raccolta: @unchecked Sendable {
    private let lucchetto = NSLock()
    private var salvati: [(url: URL, byte: Int, righe: Int, jpegValido: Bool)] = []
    private var errori: [String] = []

    /// Salva subito la pagina su disco, così resta anche se la scansione si interrompe a metà.
    func salva(_ pagina: BrotherPageData, in cartella: URL) {
        lucchetto.lock()
        defer { lucchetto.unlock() }
        let numero = String(salvati.count + 1)
        let nome = "pagina-" + String(repeating: "0", count: max(0, 3 - numero.count)) + numero + ".jpg"
        let url = cartella.appendingPathComponent(nome)
        do {
            try pagina.jpeg.write(to: url)
            let dati = pagina.jpeg
            let valido = dati.count > 4 && dati.prefix(2) == Data([0xFF, 0xD8]) && dati.suffix(2) == Data([0xFF, 0xD9])
            salvati.append((url, dati.count, pagina.lines, valido))
        } catch {
            errori.append(messaggio(ScanError.io("\(nome): \(error.localizedDescription)")))
        }
    }

    var contenuto: (salvati: [(url: URL, byte: Int, righe: Int, jpegValido: Bool)], errori: [String]) {
        lucchetto.lock()
        defer { lucchetto.unlock() }
        return (salvati, errori)
    }
}

/// Il giro completo di diagnostica. Non dipende da Network.framework: il trasporto arriva da fuori,
/// così la logica compila ed è provabile anche su Linux.
final class Diagnosi {
    static let codiceRiuscito: Int32 = 0
    static let codiceFallito: Int32 = 1
    static let codiceNessunBrother: Int32 = 3

    private let opzioni: Opzioni
    private let connettore: any ByteStreamConnector
    private let stampa: (String) -> Void
    private let adesso: Date
    private var righe: [String] = []
    private var errori: [String] = []
    private var log = DiagnosticLog()
    private let raccolta = Raccolta()

    init(opzioni: Opzioni, connettore: any ByteStreamConnector, adesso: Date = Date(), stampa: @escaping (String) -> Void) {
        self.opzioni = opzioni
        self.connettore = connettore
        self.adesso = adesso
        self.stampa = stampa
    }

    /// Cartella di uscita: quella chiesta, oppure `~/Desktop/MascaScan-diagnostica-<data-ora>/`.
    static func cartellaDiUscita(opzioni: Opzioni, adesso: Date) -> URL {
        if let uscita = opzioni.uscita {
            return URL(fileURLWithPath: NSString(string: uscita).expandingTildeInPath, isDirectory: true)
        }
        let formato = DateFormatter()
        formato.locale = Locale(identifier: "en_US_POSIX")
        formato.dateFormat = "yyyyMMdd-HHmmss"
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Desktop", isDirectory: true)
            .appendingPathComponent("MascaScan-diagnostica-\(formato.string(from: adesso))", isDirectory: true)
    }

    /// Esegue tutto e restituisce il codice di uscita del processo.
    func esegui() async -> Int32 {
        let cartella = Self.cartellaDiUscita(opzioni: opzioni, adesso: adesso)
        do {
            try FileManager.default.createDirectory(at: cartella, withIntermediateDirectories: true)
        } catch {
            stampa("ERRORE: " + messaggio(ScanError.io("non riesco a creare \(cartella.path): \(error.localizedDescription)")))
            return Self.codiceFallito
        }
        let fileRegistro = cartella.appendingPathComponent("registro.txt")
        log = DiagnosticLog(fileURL: fileRegistro)

        riga("MascaScan — strumento diagnostico")
        riga("Sistema: \(ProcessInfo.processInfo.operatingSystemVersionString), \(Self.architettura)")
        riga("Opzioni: \(CommandLine.arguments.dropFirst().joined(separator: " "))")
        riga("Cartella: \(cartella.path)")

        // Destinazioni Brother da provare: l'host indicato, oppure ciò che annuncia `_scanner._tcp`.
        var destinazioni: [(host: String, porta: Int)] = []
        var nessunBrother = false
        if let host = opzioni.host {
            riga("")
            riga("== Scoperta Bonjour: saltata (--host \(host)) ==")
            destinazioni.append((host, opzioni.porta ?? BrotherProtocol.port))
        } else {
            riga("")
            riga("== Scoperta Bonjour (\(Self.numero(opzioni.attesa)) s) ==")
            let esito = await Scoperta.esegui(attesa: opzioni.attesa, log: log)
            for tipo in Scoperta.tipi {
                let servizi = esito.servizi.filter { $0.tipo == tipo }
                if servizi.isEmpty { riga("\(tipo): nessun servizio") }
                for servizio in servizi {
                    let indirizzo = servizio.host.map { "\($0):\(servizio.porta ?? 0)" } ?? "host non risolto"
                    riga("\(tipo): «\(servizio.nome)»  \(indirizzo)  TXT: \(servizio.txt.isEmpty ? "(vuoto)" : servizio.txt)")
                }
            }
            for problema in esito.problemi { errore("Scoperta: \(problema)") }
            for servizio in esito.servizi where servizio.tipo == "_scanner._tcp" {
                guard let host = servizio.host else { continue }
                let porta = opzioni.porta ?? servizio.porta ?? BrotherProtocol.port
                if !destinazioni.contains(where: { $0.host == host && $0.porta == porta }) {
                    destinazioni.append((host, porta))
                }
            }
            if destinazioni.isEmpty {
                nessunBrother = true
                errore(messaggio(ScanError.deviceNotFound("nessun Brother annuncia _scanner._tcp in rete; riprova con --host <nome>")))
            }
        }

        for destinazione in destinazioni {
            await provaBrother(host: destinazione.host, porta: destinazione.porta, cartella: cartella)
        }

        let contenuto = raccolta.contenuto
        for problema in contenuto.errori { errore("Salvataggio: \(problema)") }

        riga("")
        riga("== RIEPILOGO ==")
        riga("Scanner Brother provati: \(destinazioni.count)")
        riga("Pagine salvate: \(contenuto.salvati.count)")
        if errori.isEmpty {
            riga("Esito: RIUSCITO")
        } else {
            riga("Esito: FALLITO (\(errori.count) \(errori.count == 1 ? "problema" : "problemi"))")
            for (indice, testo) in errori.enumerated() { riga("  \(indice + 1). \(testo)") }
        }
        riga("Registro: \(fileRegistro.path)")

        let fileRiepilogo = cartella.appendingPathComponent("riepilogo.txt")
        try? (righe.joined(separator: "\n") + "\n").write(to: fileRiepilogo, atomically: true, encoding: .utf8)

        if errori.isEmpty { return Self.codiceRiuscito }
        return nessunBrother ? Self.codiceNessunBrother : Self.codiceFallito
    }

    // MARK: - Brother

    /// Due connessioni separate, come farà il motore: una per saluto e geometria a 300 DPI,
    /// una (a richiesta) per la scansione a 150 DPI.
    private func provaBrother(host: String, porta: Int, cartella: URL) async {
        riga("")
        riga("== Brother \(host):\(porta) ==")

        guard let primo = await connetti(host: host, porta: porta, scopo: "saluto e geometria a 300 DPI") else { return }
        var salutoRiuscito = false
        do {
            let saluto = try await primo.handshake()
            salutoRiuscito = true
            riga("Saluto: \(saluto)")
            let geometria = try await primo.query(resolution: 300)
            riga("Geometria a 300 DPI: \(Self.descrizione(geometria))")
        } catch {
            errore("\(host) — \(salutoRiuscito ? "geometria a 300 DPI" : "saluto"): \(messaggio(error))")
        }
        await primo.close()
        await log.note("connessione chiusa")

        guard opzioni.scansiona else {
            riga("Scansione: non richiesta (aggiungi --scansiona)")
            return
        }
        guard salutoRiuscito else {
            riga("Scansione: saltata perché il saluto è fallito")
            return
        }

        let sorgente = opzioni.adf ? "alimentatore" : "piano"
        guard let secondo = await connetti(host: host, porta: porta, scopo: "scansione a 150 DPI dal \(sorgente)") else { return }
        let prima = raccolta.contenuto.salvati.count
        do {
            _ = try await secondo.handshake()
            let geometria = try await secondo.query(resolution: 150)
            riga("Geometria a 150 DPI: \(Self.descrizione(geometria))")
            // Lo scanner sceglie da solo: dichiara l'alimentatore solo se c'è carta dentro.
            let daAlimentatore = geometria.source == .feeder
            if opzioni.adf && !daAlimentatore {
                riga("Lo scanner non vede fogli nell'alimentatore: scansione non avviata.")
                throw ScanError.feederEmpty
            }
            if !opzioni.adf && daAlimentatore {
                riga("Nota: c'è carta nell'alimentatore, lo scanner acquisisce da lì anche se è stato chiesto il piano.")
            }
            let regione = BrotherProtocol.region(for: .a4, geometry: geometria)
            riga("Regione A4: x \(regione.x), y \(regione.y), \(regione.width) × \(regione.height) px")
            riga("Scansione dal \(sorgente) in corso…")
            let raccolta = self.raccolta
            let pagine = try await secondo.scan(resolution: 150, region: regione, feeder: daAlimentatore) { pagina in
                raccolta.salva(pagina, in: cartella)
            }
            riga("Scansione: \(pagine.count) \(pagine.count == 1 ? "pagina ricevuta" : "pagine ricevute")")
            if pagine.isEmpty { errore("\(host) — scansione: nessuna pagina ricevuta.") }
        } catch {
            errore("\(host) — scansione a 150 DPI dal \(sorgente): \(messaggio(error))")
        }
        await secondo.close()
        await log.note("connessione chiusa")

        for salvata in raccolta.contenuto.salvati.dropFirst(prima) {
            riga("  \(salvata.url.lastPathComponent): \(salvata.byte) byte, \(salvata.righe) righe, JPEG \(salvata.jpegValido ? "valido" : "NON valido")")
            if !salvata.jpegValido {
                errore("\(host) — \(salvata.url.lastPathComponent) non inizia o non finisce come un JPEG.")
            }
        }
    }

    private func connetti(host: String, porta: Int, scopo: String) async -> BrotherClient? {
        await log.note("connessione a \(host):\(porta) per \(scopo)")
        do {
            let flusso = try await connettore.connect(host: host, port: porta, timeout: .seconds(5))
            riga("Connessione TCP (\(scopo)): riuscita")
            return BrotherClient(stream: flusso, log: log)
        } catch {
            errore("\(host):\(porta) — connessione per \(scopo): \(messaggio(error))")
            return nil
        }
    }

    // MARK: - Testo

    private static func descrizione(_ geometria: BrotherGeometry) -> String {
        let sorgente = geometria.source == .feeder ? "alimentatore" : "piano"
        return "\(geometria.xResolution) × \(geometria.yResolution) DPI, sorgente \(sorgente), "
            + "\(geometria.widthMillimeters) × \(geometria.heightMillimeters) mm, "
            + "\(geometria.widthPixels) × \(geometria.heightPixels) px"
    }

    private static func numero(_ valore: Double) -> String {
        valore == valore.rounded() ? String(Int(valore)) : String(valore)
    }

    private static var architettura: String {
        #if arch(x86_64)
        "x86_64"
        #elseif arch(arm64)
        "arm64"
        #else
        "architettura sconosciuta"
        #endif
    }

    private func riga(_ testo: String) {
        righe.append(testo)
        stampa(testo)
    }

    private func errore(_ testo: String) {
        errori.append(testo)
        riga("ERRORE: \(testo)")
    }
}
