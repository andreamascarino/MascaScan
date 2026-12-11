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

/// Esito di un passo della diagnosi, per il riepilogo finale.
enum EsitoPasso: Equatable {
    case ok
    case fallito(String)
    /// Lo scanner non c'era su quel protocollo e l'altro ha risposto: non è un errore.
    case assente(String)
}

struct PassoDiag: Equatable {
    var nome: String
    var esito: EsitoPasso
}

/// Il giro completo di diagnostica. Non dipende da Network.framework: trasporti e fonte dei servizi
/// arrivano da fuori, così la logica compila ed è provabile anche su Linux.
final class Diagnosi {
    static let codiceRiuscito: Int32 = 0
    static let codiceFallito: Int32 = 1
    static let codiceNessunoScanner: Int32 = 3

    let opzioni: Opzioni
    let connettore: any ByteStreamConnector
    /// Trasporto HTTP per eSCL. Se assente i passi eSCL falliscono con un messaggio chiaro.
    let trasporto: (any HTTPTransport)?
    let fonte: any FonteServizi
    let politica: ESCLRetryPolicy
    private let stampa: (String) -> Void
    private let adesso: Date
    var righe: [String] = []
    var errori: [String] = []
    var passi: [PassoDiag] = []
    var log = DiagnosticLog()
    let raccolta = Raccolta()
    /// Pagine eSCL salvate (nome file) e problemi nel salvarle.
    var pagineESCL: [String] = []
    var scannerESCLProvati = 0
    var raggiuntoESCL = false
    var raggiuntoBrother = false

    init(
        opzioni: Opzioni,
        connettore: any ByteStreamConnector,
        trasporto: (any HTTPTransport)? = nil,
        fonte: any FonteServizi = FonteDnsSd(),
        politica: ESCLRetryPolicy = .default,
        adesso: Date = Date(),
        stampa: @escaping (String) -> Void
    ) {
        self.opzioni = opzioni
        self.connettore = connettore
        self.trasporto = trasporto
        self.fonte = fonte
        self.politica = politica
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

        let faEscl = opzioni.protocollo != .brother
        let faBrother = opzioni.protocollo != .escl

        riga("MascaScan — strumento diagnostico")
        riga("Sistema: \(ProcessInfo.processInfo.operatingSystemVersionString), \(Self.architettura)")
        riga("Opzioni: \(CommandLine.arguments.dropFirst().joined(separator: " "))")
        riga("Protocollo: \(opzioni.protocollo.rawValue)")
        riga("Cartella: \(cartella.path)")

        // Destinazioni da provare: l'host indicato, oppure ciò che annuncia Bonjour.
        var destinazioniBrother: [(host: String, porta: Int)] = []
        var scannerESCL: [ScannerESCL] = []
        var nessunoScanner = false
        let inModoHost = opzioni.host != nil
        if let host = opzioni.host {
            riga("")
            riga("== Scoperta Bonjour: saltata (--host \(host)) ==")
            if faEscl { scannerESCL.append(ScannerESCL.daHost(host, opzioni: opzioni)) }
            if faBrother { destinazioniBrother.append((host, opzioni.porta ?? BrotherProtocol.port)) }
        } else {
            riga("")
            riga("== Scoperta Bonjour (\(Self.numero(opzioni.attesa)) s) ==")
            let esito = await fonte.scopri(attesa: opzioni.attesa, log: log)
            for tipo in Scoperta.tipi {
                let servizi = esito.servizi.filter { $0.tipo == tipo }
                if servizi.isEmpty { riga("\(tipo): nessun servizio") }
                for servizio in servizi {
                    let indirizzo = servizio.host.map { "\($0):\(servizio.porta ?? 0)" } ?? "host non risolto"
                    riga("\(tipo): «\(servizio.nome)»  \(indirizzo)  TXT: \(servizio.txt.isEmpty ? "(vuoto)" : servizio.txt)")
                }
            }
            for problema in esito.problemi { errore("Scoperta: \(problema)") }
            if faEscl { scannerESCL = ScannerESCL.raggruppa(esito.servizi) }
            if faBrother {
                for servizio in esito.servizi where servizio.tipo == "_scanner._tcp" {
                    guard let host = servizio.host else { continue }
                    guard Self.eBrother(servizio) else {
                        riga("Nota: «\(servizio.nome)» annuncia _scanner._tcp ma non è un Brother: ignorato dal motore Brother.")
                        continue
                    }
                    let porta = opzioni.porta ?? servizio.porta ?? BrotherProtocol.port
                    if !destinazioniBrother.contains(where: { $0.host == host && $0.porta == porta }) {
                        destinazioniBrother.append((host, porta))
                    }
                }
            }
            if scannerESCL.isEmpty && destinazioniBrother.isEmpty {
                nessunoScanner = true
                let cosa = switch opzioni.protocollo {
                case .escl: "nessuno scanner eSCL/AirScan annuncia _uscan._tcp o _uscans._tcp in rete"
                case .brother: "nessun Brother annuncia _scanner._tcp in rete"
                case .tutti: "nessuno scanner annuncia _uscan._tcp, _uscans._tcp o _scanner._tcp in rete"
                }
                errore(messaggio(ScanError.deviceNotFound("\(cosa); riprova con --host <nome>")))
            }
        }

        // eSCL per primo, poi Brother.
        let inizioESCL = passi.count, erroriPrimaESCL = errori.count
        for scanner in scannerESCL {
            await provaESCL(scanner: scanner, cartella: cartella)
        }
        let fineESCL = passi.count, erroriDopoESCL = errori.count
        for destinazione in destinazioniBrother {
            await passo("Brother \(destinazione.host):\(destinazione.porta)") {
                await provaBrother(host: destinazione.host, porta: destinazione.porta, cartella: cartella)
            }
        }

        // Con --host e «tutti» lo scanner parla di solito un solo protocollo: l'altro che non risponde
        // non è un errore, purché il primo sia stato raggiunto.
        var note: [String] = []
        if inModoHost, faEscl, faBrother, raggiuntoESCL != raggiuntoBrother {
            let nonRaggiunto = raggiuntoESCL ? "Brother" : "eSCL"
            note.append("Nota: su \(opzioni.host ?? "") risponde solo \(raggiuntoESCL ? "eSCL" : "Brother"); \(nonRaggiunto) non risponde e non è considerato un errore.")
            let intervallo = raggiuntoESCL ? fineESCL..<passi.count : inizioESCL..<fineESCL
            for indice in intervallo {
                if case let .fallito(motivo) = passi[indice].esito { passi[indice].esito = .assente(motivo) }
            }
            if raggiuntoESCL {
                errori.removeSubrange(erroriDopoESCL..<errori.count)
            } else {
                errori.removeSubrange(erroriPrimaESCL..<erroriDopoESCL)
            }
        }

        let contenuto = raccolta.contenuto
        for problema in contenuto.errori { errore("Salvataggio: \(problema)") }

        riga("")
        riga("== RIEPILOGO ==")
        riga("Scanner trovati: eSCL \(scannerESCL.count), Brother \(destinazioniBrother.count)")
        if !passi.isEmpty {
            riga("Passi:")
            for p in passi {
                switch p.esito {
                case .ok: riga("  OK        \(p.nome)")
                case let .fallito(motivo): riga("  FALLITO   \(p.nome) — \(motivo)")
                case let .assente(motivo): riga("  ASSENTE   \(p.nome) — \(motivo)")
                }
            }
        }
        for testo in note { riga(testo) }
        riga("Pagine salvate: \(contenuto.salvati.count + pagineESCL.count) (Brother \(contenuto.salvati.count), eSCL \(pagineESCL.count))")
        if errori.isEmpty {
            riga("Esito: RIUSCITO")
        } else {
            riga("Esito: FALLITO (\(errori.count) \(errori.count == 1 ? "problema" : "problemi"))")
            for (indice, testo) in errori.enumerated() { riga("  \(indice + 1). \(testo)") }
        }
        riga("Cartella: \(cartella.path)")
        riga("Registro: \(fileRegistro.path)")

        let fileRiepilogo = cartella.appendingPathComponent("riepilogo.txt")
        try? (righe.joined(separator: "\n") + "\n").write(to: fileRiepilogo, atomically: true, encoding: .utf8)

        if errori.isEmpty { return Self.codiceRiuscito }
        return nessunoScanner ? Self.codiceNessunoScanner : Self.codiceFallito
    }

    /// Esegue un passo e ne annota l'esito: fallito se nel frattempo sono comparsi errori.
    func passo(_ nome: String, _ corpo: () async -> Void) async {
        let prima = errori.count
        await corpo()
        if errori.count > prima {
            let altri = errori.count - prima - 1
            passi.append(PassoDiag(nome: nome, esito: .fallito(errori[prima] + (altri > 0 ? " (+\(altri) altri)" : ""))))
        } else {
            passi.append(PassoDiag(nome: nome, esito: .ok))
        }
    }

    /// Un servizio `_scanner._tcp` è Brother se lo dice il nome o il TXT, o se usa la porta 54921.
    static func eBrother(_ servizio: ServizioTrovato) -> Bool {
        servizio.porta == BrotherProtocol.port
            || servizio.nome.lowercased().contains("brother")
            || servizio.txt.lowercased().contains("brother")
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
            raggiuntoBrother = true
            riga("Connessione TCP (\(scopo)): riuscita")
            return BrotherClient(stream: flusso, log: log)
        } catch {
            errore("\(host):\(porta) — connessione per \(scopo): \(messaggio(error))")
            return nil
        }
    }

    // MARK: - Testo

    static func descrizione(_ geometria: BrotherGeometry) -> String {
        let sorgente = geometria.source == .feeder ? "alimentatore" : "piano"
        return "\(geometria.xResolution) × \(geometria.yResolution) DPI, sorgente \(sorgente), "
            + "\(geometria.widthMillimeters) × \(geometria.heightMillimeters) mm, "
            + "\(geometria.widthPixels) × \(geometria.heightPixels) px"
    }

    static func numero(_ valore: Double) -> String {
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

    func riga(_ testo: String) {
        righe.append(testo)
        stampa(testo)
    }

    func errore(_ testo: String) {
        errori.append(testo)
        riga("ERRORE: \(testo)")
    }
}
