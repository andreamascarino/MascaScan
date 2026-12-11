import Foundation
import MascaScanCore

/// Un endpoint eSCL: un servizio `_uscan._tcp` (HTTP) o `_uscans._tcp` (HTTPS) di uno scanner.
struct EndpointESCL: Equatable, Sendable {
    var host: String
    var porta: Int
    var tls: Bool
    /// Percorso base normalizzato (`/eSCL`, dal campo TXT `rs`).
    var percorso: String
    /// Record TXT grezzo come lo stampa `dns-sd` (vuoto con `--host`).
    var txt: String = ""

    var etichetta: String { tls ? "https" : "http" }
    var tipoServizio: String { tls ? ESCLDiscovery.httpsServiceType : ESCLDiscovery.httpServiceType }
}

/// Uno scanner eSCL fisico: una o due voci Bonjour con lo stesso nome (HTTP e HTTPS).
struct ScannerESCL: Equatable, Sendable {
    var nome: String
    var endpoints: [EndpointESCL]

    /// Raggruppa per nome d'istanza i servizi `_uscan._tcp` e `_uscans._tcp` risolti; HTTP prima di HTTPS.
    static func raggruppa(_ servizi: [ServizioTrovato]) -> [ScannerESCL] {
        var risultato: [ScannerESCL] = []
        for servizio in servizi where servizio.tipo == ESCLDiscovery.httpServiceType || servizio.tipo == ESCLDiscovery.httpsServiceType {
            guard let host = servizio.host else { continue }
            let tls = ESCLDiscovery.usesTLS(serviceType: servizio.tipo)
            let coppie = DnsSdParser.coppieTXT(servizio.txt)
            let rs = coppie.first { $0.chiave.lowercased() == "rs" }?.valore
            let endpoint = EndpointESCL(
                host: host,
                porta: (servizio.porta ?? 0) > 0 ? servizio.porta! : (tls ? 443 : 80),
                tls: tls,
                percorso: ESCLPath.normalizeBase(rs),
                txt: servizio.txt
            )
            if let indice = risultato.firstIndex(where: { $0.nome == servizio.nome }) {
                risultato[indice].endpoints.append(endpoint)
            } else {
                risultato.append(ScannerESCL(nome: servizio.nome, endpoints: [endpoint]))
            }
        }
        for indice in risultato.indices {
            risultato[indice].endpoints.sort { !$0.tls && $1.tls }
        }
        return risultato
    }

    /// Scanner indicato con `--host`: un solo endpoint, con porta e percorso delle opzioni.
    static func daHost(_ host: String, opzioni: Opzioni) -> ScannerESCL {
        ScannerESCL(nome: host, endpoints: [
            EndpointESCL(
                host: host,
                porta: opzioni.porta ?? (opzioni.tls ? 443 : 80),
                tls: opzioni.tls,
                percorso: ESCLPath.normalizeBase(opzioni.percorso)
            ),
        ])
    }
}

extension Diagnosi {
    // MARK: - Diagnosi eSCL

    func provaESCL(scanner: ScannerESCL, cartella: URL) async {
        scannerESCLProvati += 1
        let prefisso = scannerESCLProvati > 1 ? "scanner\(scannerESCLProvati)-" : ""
        riga("")
        riga("== eSCL «\(scanner.nome)» ==")

        var funzionanti: [(endpoint: EndpointESCL, base: String)] = []
        for endpoint in scanner.endpoints {
            let etichetta = endpoint.etichetta
            let nomePasso = "eSCL «\(scanner.nome)» \(etichetta)"
            riga("-- Endpoint \(etichetta): \(endpoint.host):\(endpoint.porta)\(endpoint.percorso)")
            if !endpoint.txt.isEmpty {
                riga("   Servizio \(endpoint.tipoServizio), TXT completo:")
                for coppia in DnsSdParser.coppieTXT(endpoint.txt) {
                    riga("     \(coppia.chiave) = \(coppia.valore)")
                }
            }
            await log.note("eSCL «\(scanner.nome)» \(etichetta): \(endpoint.host):\(endpoint.porta) base \(endpoint.percorso), TXT: \(endpoint.txt.isEmpty ? "(nessuno)" : endpoint.txt)")

            var baseEffettiva = endpoint.percorso
            var capabilitiesLette = false
            await passo("\(nomePasso): ScannerCapabilities") {
                if let base = await leggiCapabilities(endpoint, prefisso: prefisso, cartella: cartella) {
                    baseEffettiva = base
                    capabilitiesLette = true
                }
            }
            await passo("\(nomePasso): ScannerStatus") {
                await leggiStatus(endpoint, base: baseEffettiva, prefisso: prefisso, cartella: cartella)
            }
            if capabilitiesLette { funzionanti.append((endpoint, baseEffettiva)) }
        }

        guard opzioni.scansiona else {
            riga("Scansione eSCL: non richiesta (aggiungi --scansiona)")
            return
        }
        guard !funzionanti.isEmpty else {
            riga("Scansione eSCL: saltata perché ScannerCapabilities non si è letto su nessun endpoint")
            return
        }
        // Si prova il primo endpoint che ha risposto; se la scansione fallisce, il successivo.
        for (endpoint, base) in funzionanti {
            var riuscita = false
            await passo("eSCL «\(scanner.nome)» \(endpoint.etichetta): scansione") {
                riuscita = await scansionaESCL(scanner: scanner, endpoint: endpoint, base: base, cartella: cartella)
            }
            if riuscita { break }
        }
    }

    /// `GET <base>/<suffisso>`. Una risposta HTTP qualsiasi (anche 404) vuol dire che lo scanner c'è.
    private func richiediESCL(_ endpoint: EndpointESCL, base: String, suffisso: String) async throws(ScanError) -> HTTPResponse {
        guard let trasporto else { throw .io("trasporto HTTP non disponibile in questo ambiente") }
        let richiesta = HTTPRequest(
            method: "GET",
            host: endpoint.host,
            port: endpoint.porta,
            useTLS: endpoint.tls,
            path: ESCLPath.join(base, suffisso),
            timeout: .seconds(15)
        )
        let url = "\(endpoint.etichetta)://\(endpoint.host):\(endpoint.porta)\(richiesta.path)"
        await log.note("eSCL: GET \(url)")
        let risposta = try await trasporto.perform(richiesta, log: log)
        raggiuntoESCL = true
        await log.note("eSCL: GET \(url) → HTTP \(risposta.status), \(risposta.body.count) byte")
        return risposta
    }

    /// Legge e riassume `ScannerCapabilities`. Restituisce il percorso base che ha funzionato, o `nil`.
    private func leggiCapabilities(_ endpoint: EndpointESCL, prefisso: String, cartella: URL) async -> String? {
        var base = endpoint.percorso
        do {
            var risposta = try await richiediESCL(endpoint, base: base, suffisso: "ScannerCapabilities")
            if risposta.status == 404, base != ESCLPath.defaultBase {
                riga("   ScannerCapabilities: HTTP 404 su \(base), riprovo con \(ESCLPath.defaultBase)")
                base = ESCLPath.defaultBase
                risposta = try await richiediESCL(endpoint, base: base, suffisso: "ScannerCapabilities")
            }
            salvaXML(risposta.body, nome: "\(prefisso)capabilities-\(endpoint.etichetta).xml", cartella: cartella)
            riga("   ScannerCapabilities: HTTP \(risposta.status), \(risposta.body.count) byte")
            guard risposta.status == 200 else {
                errore("eSCL \(endpoint.etichetta) \(endpoint.host):\(endpoint.porta) — ScannerCapabilities: HTTP \(risposta.status)")
                return nil
            }
            let capacita = try ESCLCapabilities(xml: risposta.body)
            for testo in Self.riassunto(capacita) { riga("   " + testo) }
            return base
        } catch {
            errore("eSCL \(endpoint.etichetta) \(endpoint.host):\(endpoint.porta) — ScannerCapabilities: \(messaggio(error))")
            return nil
        }
    }

    private func leggiStatus(_ endpoint: EndpointESCL, base: String, prefisso: String, cartella: URL) async {
        do {
            let risposta = try await richiediESCL(endpoint, base: base, suffisso: "ScannerStatus")
            salvaXML(risposta.body, nome: "\(prefisso)status-\(endpoint.etichetta).xml", cartella: cartella)
            riga("   ScannerStatus: HTTP \(risposta.status), \(risposta.body.count) byte")
            guard risposta.status == 200 else {
                errore("eSCL \(endpoint.etichetta) \(endpoint.host):\(endpoint.porta) — ScannerStatus: HTTP \(risposta.status)")
                return
            }
            let stato = try ESCLStatus(xml: risposta.body)
            for testo in Self.riassunto(stato) { riga("   " + testo) }
        } catch {
            errore("eSCL \(endpoint.etichetta) \(endpoint.host):\(endpoint.porta) — ScannerStatus: \(messaggio(error))")
        }
    }

    private func salvaXML(_ dati: Data, nome: String, cartella: URL) {
        guard !dati.isEmpty else { return }
        do {
            try dati.write(to: cartella.appendingPathComponent(nome))
        } catch {
            errore("Salvataggio: " + messaggio(ScanError.io("\(nome): \(error.localizedDescription)")))
        }
    }

    // MARK: - Scansione

    /// Una scansione a 150 DPI a colori in JPEG con il motore eSCL vero. Restituisce `true` se arriva almeno una pagina.
    private func scansionaESCL(scanner: ScannerESCL, endpoint: EndpointESCL, base: String, cartella: URL) async -> Bool {
        guard let trasporto else {
            errore("eSCL — scansione: trasporto HTTP non disponibile in questo ambiente")
            return false
        }
        let sorgente: ScanSource = opzioni.adf ? .feeder : .flatbed
        let impostazioni = ScanSettings(
            source: sorgente,
            colorMode: .color,
            resolution: 150,
            paperSize: .a4,
            outputFormat: .jpeg
        )
        let dispositivo = ESCLDiscovery.device(
            serviceName: scanner.nome,
            serviceType: endpoint.tipoServizio,
            host: endpoint.host,
            port: endpoint.porta,
            txt: ["rs": base]
        )
        let sessione = DiagnosticSession()
        let logScansione = await sessione.start(fileURL: cartella.appendingPathComponent("registro-scansione-escl-\(endpoint.etichetta).txt"))
        let motore = ESCLScanEngine(transport: trasporto, browser: nil, diagnostics: sessione, policy: politica)

        riga("Scansione eSCL (\(endpoint.etichetta)) a 150 DPI a colori dal \(sorgente == .feeder ? "alimentatore" : "piano")…")
        let prima = pagineESCL.count
        var errore: (any Error)?
        do {
            for try await evento in motore.scan(dispositivo, settings: impostazioni) {
                switch evento {
                case let .progress(_, testo):
                    riga("   … \(testo)")
                case let .page(pagina):
                    salvaPagina(pagina, cartella: cartella)
                case .finished:
                    break
                }
            }
        } catch {
            errore = error
        }
        // Lo scambio HTTP completo della scansione entra anche nel registro principale.
        await log.note("--- scambio HTTP della scansione eSCL (\(endpoint.etichetta)) ---\n" + (await logScansione.text))
        if let errore {
            let testo = messaggio(errore)
            await log.note("scansione eSCL fallita: \(testo)")
            self.errore("eSCL \(endpoint.etichetta) — scansione: \(testo)")
            return false
        }
        let ricevute = pagineESCL.count - prima
        riga("Scansione eSCL: \(ricevute) \(ricevute == 1 ? "pagina ricevuta" : "pagine ricevute")")
        if ricevute == 0 {
            self.errore("eSCL \(endpoint.etichetta) — scansione: nessuna pagina ricevuta.")
            return false
        }
        return true
    }

    private func salvaPagina(_ pagina: ScannedPage, cartella: URL) {
        switch pagina.image {
        case let .encoded(dati, tipo):
            let estensione = tipo == .jpeg ? "jpg" : tipo.rawValue
            let nome = "escl-pagina-\(pagineESCL.count + 1).\(estensione)"
            do {
                try dati.write(to: cartella.appendingPathComponent(nome))
            } catch {
                errore("Salvataggio: " + messaggio(ScanError.io("\(nome): \(error.localizedDescription)")))
                return
            }
            pagineESCL.append(nome)
            var dettaglio = "\(dati.count) byte, \(tipo.rawValue)"
            if tipo == .jpeg {
                let valido = dati.count > 4 && dati.prefix(2) == Data([0xFF, 0xD8]) && dati.suffix(2) == Data([0xFF, 0xD9])
                dettaglio += valido ? ", JPEG valido" : ", JPEG NON valido"
                if !valido { errore("eSCL — \(nome) non inizia o non finisce come un JPEG.") }
            }
            riga("   \(nome): \(dettaglio)")
        case .raw:
            errore("eSCL — pagina ricevuta non codificata: non salvata.")
        }
    }

    // MARK: - Riassunti leggibili

    static func riassunto(_ c: ESCLCapabilities) -> [String] {
        var righe: [String] = []
        righe.append("Modello: \(c.makeAndModel ?? "(non indicato)")  versione eSCL: \(c.version ?? "(non indicata)")")
        if let seriale = c.serialNumber { righe.append("Numero di serie: \(seriale)") }
        if let uuid = c.uuid { righe.append("UUID: \(uuid)") }
        let sorgenti: [(String, ESCLInputCaps?)] = [
            ("Piano", c.platen), ("Alimentatore fronte", c.adfSimplex), ("Alimentatore fronte-retro", c.adfDuplex),
        ]
        var trovate = false
        for (nome, caps) in sorgenti {
            guard let caps else { continue }
            trovate = true
            righe.append("\(nome):")
            if let w = caps.maxWidth, let h = caps.maxHeight {
                righe.append("  dimensioni massime: \(w) × \(h) (1/300 di pollice) = \(mm(w)) × \(mm(h)) mm")
            }
            if let w = caps.minWidth, let h = caps.minHeight {
                righe.append("  dimensioni minime: \(w) × \(h) (1/300 di pollice)")
            }
            righe.append("  modi colore: \(elenco(caps.colorModes.map(\.rawValue)))")
            let formati = elenco(caps.documentFormats)
            righe.append("  formati: \(formati)\(caps.declaresDocumentFormatExt ? " (con DocumentFormatExt)" : "")")
            righe.append("  risoluzioni: \(elenco(caps.resolutions.map(String.init))) DPI")
        }
        if !trovate { righe.append("Nessuna sorgente dichiarata (né piano né alimentatore).") }
        return righe
    }

    static func riassunto(_ s: ESCLStatus) -> [String] {
        var righe = ["Stato: \(descrizione(s.state))"]
        if let adf = s.adfState { righe.append("Alimentatore: \(descrizione(adf))") }
        if let versione = s.version { righe.append("Versione eSCL: \(versione)") }
        righe.append("Lavori elencati: \(s.jobs.count)")
        return righe
    }

    static func descrizione(_ stato: ESCLScannerState) -> String {
        switch stato {
        case .idle: "Idle (a riposo)"
        case .processing: "Processing (sta lavorando)"
        case .testing: "Testing (si sta preparando)"
        case .stopped: "Stopped (fermo: errore o intervento richiesto)"
        case .down: "Down (non disponibile)"
        case let .other(testo): "\(testo) (stato sconosciuto)"
        }
    }

    static func descrizione(_ stato: ESCLAdfState) -> String {
        switch stato {
        case .empty: "ScannerAdfEmpty (vuoto)"
        case .loaded: "ScannerAdfLoaded (fogli presenti)"
        case .processing: "ScannerAdfProcessing (in lavoro)"
        case .jam: "ScannerAdfJam (carta inceppata)"
        case .doorOpen: "ScannerAdfDoorOpen (sportello aperto)"
        case .hatchOpen: "ScannerAdfHatchOpen (coperchio aperto)"
        case .mispick: "ScannerAdfMispick (foglio non preso)"
        case .multipickDetected: "ScannerAdfMultipickDetected (più fogli presi insieme)"
        case .duplexPageTooShort: "ScannerAdfDuplexPageTooShort"
        case .duplexPageTooLong: "ScannerAdfDuplexPageTooLong"
        case .inputTrayFailed: "ScannerAdfInputTrayFailed"
        case .inputTrayOverloaded: "ScannerAdfInputTrayOverloaded (troppi fogli)"
        case let .other(testo): "\(testo) (stato sconosciuto)"
        }
    }

    private static func mm(_ trecentesimi: Int) -> Int {
        Int((Double(trecentesimi) / 300 * 25.4).rounded())
    }

    private static func elenco(_ voci: [String]) -> String {
        voci.isEmpty ? "(non dichiarati)" : voci.joined(separator: ", ")
    }
}
