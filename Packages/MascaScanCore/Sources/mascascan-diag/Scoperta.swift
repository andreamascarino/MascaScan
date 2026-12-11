import Foundation
import MascaScanCore

/// Un servizio Bonjour trovato in rete.
struct ServizioTrovato: Equatable, Sendable {
    var tipo: String
    var nome: String
    var dominio: String
    var host: String?
    var porta: Int?
    /// Record TXT così come lo stampa `dns-sd` (coppie `chiave=valore` separate da spazi).
    var txt: String = ""
}

/// Lettura dell'output testuale di `dns-sd`. Codice puro, provato dai test anche su Linux.
enum DnsSdParser {
    /// Righe di `dns-sd -B <tipo>`:
    /// `10:00:00.123  Add        2   4 local.               _scanner._tcp.       Brother MFC-9140CDN`
    /// Il nome dell'istanza è tutto ciò che segue il tipo e può contenere spazi.
    static func servizi(daElenco output: String) -> [ServizioTrovato] {
        var trovati: [ServizioTrovato] = []
        for riga in output.split(whereSeparator: \.isNewline) {
            let campi = riga.split(maxSplits: 6, omittingEmptySubsequences: true, whereSeparator: { $0 == " " || $0 == "\t" })
            guard campi.count == 7, campi[5].hasPrefix("_") else { continue }
            let servizio = ServizioTrovato(
                tipo: senzaPuntoFinale(String(campi[5])),
                nome: String(campi[6]).trimmingCharacters(in: .whitespaces),
                dominio: String(campi[4])
            )
            switch campi[1] {
            case "Add":
                // Lo stesso servizio compare una volta per interfaccia di rete.
                if !trovati.contains(servizio) { trovati.append(servizio) }
            case "Rmv":
                trovati.removeAll { $0 == servizio }
            default:
                continue
            }
        }
        return trovati
    }

    /// Righe di `dns-sd -L <nome> <tipo>`:
    /// `10:00:00.200  Nome._scanner._tcp.local. can be reached at BRN30055C4D3DCF.local.:54921 (interface 4)`
    /// seguite da una riga con il record TXT.
    static func risoluzione(daDettaglio output: String) -> (host: String, porta: Int, txt: String)? {
        let righe = output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let marcatore = " can be reached at "
        for (indice, riga) in righe.enumerated() {
            guard let inizio = riga.range(of: marcatore) else { continue }
            var destinazione = String(riga[inizio.upperBound...])
            if let coda = destinazione.range(of: " (") {
                destinazione = String(destinazione[..<coda.lowerBound])
            }
            guard let duePunti = destinazione.lastIndex(of: ":"),
                  let porta = Int(destinazione[destinazione.index(after: duePunti)...].trimmingCharacters(in: .whitespaces))
            else { continue }
            let host = senzaPuntoFinale(String(destinazione[..<duePunti]))
            guard !host.isEmpty else { continue }
            var txt = ""
            if indice + 1 < righe.count, !righe[indice + 1].contains(marcatore) {
                txt = righe[indice + 1].trimmingCharacters(in: .whitespaces)
            }
            return (host, porta, txt)
        }
        return nil
    }

    /// Coppie `chiave=valore` del record TXT stampato da `dns-sd`. Il TXT esce separato da spazi anche
    /// quando un valore ne contiene (`ty=HP ENVY 6000 series`): un pezzo che non ha la forma
    /// `chiave=` continua il valore precedente.
    static func coppieTXT(_ txt: String) -> [(chiave: String, valore: String)] {
        var coppie: [(chiave: String, valore: String)] = []
        for pezzo in txt.split(whereSeparator: { $0 == " " || $0 == "\t" }) {
            if let uguale = pezzo.firstIndex(of: "="), uguale != pezzo.startIndex,
               pezzo[..<uguale].allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." }) {
                coppie.append((String(pezzo[..<uguale]), String(pezzo[pezzo.index(after: uguale)...])))
            } else if !coppie.isEmpty {
                coppie[coppie.count - 1].valore += " " + pezzo
            }
        }
        return coppie
    }

    static func senzaPuntoFinale(_ testo: String) -> String {
        testo.hasSuffix(".") ? String(testo.dropLast()) : testo
    }
}

/// Esito della scoperta: servizi trovati e problemi incontrati (in italiano).
struct EsitoScoperta: Sendable {
    var servizi: [ServizioTrovato] = []
    var problemi: [String] = []
}

/// Fonte dei servizi di rete trovati. Iniettabile: i test ne usano una finta, senza Bonjour.
protocol FonteServizi: Sendable {
    func scopri(attesa: Double, log: DiagnosticLog) async -> EsitoScoperta
}

/// Fonte vera: `dns-sd` di macOS.
struct FonteDnsSd: FonteServizi {
    func scopri(attesa: Double, log: DiagnosticLog) async -> EsitoScoperta {
        await Scoperta.esegui(attesa: attesa, log: log)
    }
}

/// Scoperta Bonjour tramite `/usr/bin/dns-sd`, lo strumento di sistema di macOS.
///
/// Perché `dns-sd` e non `NWBrowser`: `NWBrowser` restituisce nome e TXT ma non host e porta
/// (per averli serve una connessione o la vecchia `NetService`, deprecata); `dns-sd -L` dà in una riga
/// host, porta e TXT, e il suo output grezzo finisce nel registro, confrontabile con ciò che Andrea
/// vede lanciando lo stesso comando a mano.
enum Scoperta {
    static let tipi = ["_scanner._tcp", "_uscan._tcp", "_uscans._tcp"]
    static let percorsoDnsSd = "/usr/bin/dns-sd"

    /// Cerca per `attesa` secondi in tutto: prima l'elenco dei servizi, poi (negli ultimi 2 s) host, porta e TXT.
    static func esegui(attesa: Double, log: DiagnosticLog) async -> EsitoScoperta {
        var esito = EsitoScoperta()
        guard FileManager.default.isExecutableFile(atPath: percorsoDnsSd) else {
            esito.problemi.append(messaggio(ScanError.io("manca \(percorsoDnsSd)")))
            return esito
        }
        let secondiDettaglio = min(2.0, attesa / 2)
        let secondiElenco = attesa - secondiDettaglio

        // Fase 1: elenco dei servizi, un processo per tipo, tutti insieme.
        var elenchi: [(tipo: String, comando: Comando)] = []
        for tipo in tipi {
            do {
                elenchi.append((tipo, try Comando(percorsoDnsSd, ["-B", tipo, "local."])))
            } catch {
                esito.problemi.append("dns-sd -B \(tipo): \(messaggio(error))")
            }
        }
        try? await Task.sleep(for: .seconds(secondiElenco))
        for (tipo, comando) in elenchi {
            let output = comando.ferma()
            await log.note("dns-sd -B \(tipo) local. (\(secondiElenco) s)\n\(output)")
            esito.servizi.append(contentsOf: DnsSdParser.servizi(daElenco: output))
        }

        // Fase 2: host, porta e TXT di ogni servizio trovato.
        var dettagli: [(indice: Int, comando: Comando)] = []
        for (indice, servizio) in esito.servizi.enumerated() {
            do {
                dettagli.append((indice, try Comando(percorsoDnsSd, ["-L", servizio.nome, servizio.tipo, servizio.dominio])))
            } catch {
                esito.problemi.append("dns-sd -L \(servizio.nome): \(messaggio(error))")
            }
        }
        if !dettagli.isEmpty {
            try? await Task.sleep(for: .seconds(secondiDettaglio))
        }
        for (indice, comando) in dettagli {
            let output = comando.ferma()
            let servizio = esito.servizi[indice]
            await log.note("dns-sd -L \"\(servizio.nome)\" \(servizio.tipo) \(servizio.dominio) (\(secondiDettaglio) s)\n\(output)")
            if let risolto = DnsSdParser.risoluzione(daDettaglio: output) {
                esito.servizi[indice].host = risolto.host
                esito.servizi[indice].porta = risolto.porta
                esito.servizi[indice].txt = risolto.txt
            } else {
                esito.problemi.append("\(servizio.tipo) «\(servizio.nome)»: host e porta non risolti in \(secondiDettaglio) s.")
            }
        }
        return esito
    }
}

/// Un processo figlio di cui si raccoglie l'output finché non lo si ferma.
/// `dns-sd` non termina da solo: lo si lascia lavorare per il tempo voluto e poi lo si interrompe.
struct Comando {
    private let processo = Process()
    private let tubo = Pipe()

    init(_ percorso: String, _ argomenti: [String]) throws {
        processo.executableURL = URL(fileURLWithPath: percorso)
        processo.arguments = argomenti
        processo.standardOutput = tubo
        processo.standardError = tubo
        processo.standardInput = FileHandle.nullDevice
        try processo.run()
    }

    /// Interrompe il processo e restituisce tutto ciò che ha scritto.
    func ferma() -> String {
        if processo.isRunning { processo.terminate() }
        let dati = tubo.fileHandleForReading.readDataToEndOfFile()
        processo.waitUntilExit()
        return String(decoding: dati, as: UTF8.self)
    }
}

/// Messaggio italiano di un errore: quello di `ScanError` quando possibile.
func messaggio(_ errore: any Error) -> String {
    if let scan = errore as? ScanError, let testo = scan.errorDescription { return testo }
    return errore.localizedDescription
}
