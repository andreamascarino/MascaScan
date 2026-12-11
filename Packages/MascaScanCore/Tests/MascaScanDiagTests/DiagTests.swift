import Foundation
import Testing
import MascaScanCore
@testable import mascascan_diag

@Suite("Strumento diagnostico")
struct DiagTests {
    @Test("Le opzioni si leggono tutte")
    func opzioniComplete() throws {
        let opzioni = try Argomenti.analizza(["--host", "BRN30055C4D3DCF.local", "--porta", "54921", "--uscita", "/tmp/x", "--scansiona", "--attesa", "3"])
        #expect(opzioni.host == "BRN30055C4D3DCF.local")
        #expect(opzioni.porta == 54921)
        #expect(opzioni.uscita == "/tmp/x")
        #expect(opzioni.scansiona)
        #expect(!opzioni.adf)
        #expect(opzioni.attesa == 3)
    }

    @Test("Senza opzioni valgono i predefiniti e --adf implica la scansione")
    func predefiniti() throws {
        #expect(try Argomenti.analizza([]) == Opzioni())
        let adf = try Argomenti.analizza(["--adf"])
        #expect(adf.adf && adf.scansiona)
    }

    @Test("Le opzioni sbagliate danno un errore in italiano")
    func opzioniErrate() {
        #expect(throws: ErroreArgomenti(messaggio: "Opzione sconosciuta: --boh.")) { try Argomenti.analizza(["--boh"]) }
        #expect(throws: ErroreArgomenti(messaggio: "Manca il valore dopo --host.")) { try Argomenti.analizza(["--host"]) }
        #expect(throws: ErroreArgomenti(messaggio: "Manca il valore dopo --host.")) { try Argomenti.analizza(["--host", "--scansiona"]) }
        #expect(throws: ErroreArgomenti(messaggio: "Porta non valida: 70000.")) { try Argomenti.analizza(["--porta", "70000"]) }
    }

    @Test("L'elenco di dns-sd -B dà i servizi, con nomi che contengono spazi e senza doppioni")
    func elencoDnsSd() {
        let output = """
        Browsing for _scanner._tcp.local.
        DATE: ---Fri 11 Dec 2026---
        10:00:00.000  ...STARTING...
        Timestamp     A/R    Flags  if Domain               Service Type         Instance Name
        10:00:00.123  Add        3   4 local.               _scanner._tcp.       Brother MFC-9140CDN
        10:00:00.124  Add        2   6 local.               _scanner._tcp.       Brother MFC-9140CDN
        10:00:00.200  Add        2   4 local.               _scanner._tcp.       Vecchio
        10:00:01.000  Rmv        0   4 local.               _scanner._tcp.       Vecchio
        """
        #expect(DnsSdParser.servizi(daElenco: output) == [
            ServizioTrovato(tipo: "_scanner._tcp", nome: "Brother MFC-9140CDN", dominio: "local."),
        ])
        #expect(DnsSdParser.servizi(daElenco: "Browsing for _uscan._tcp.local.\n").isEmpty)
    }

    @Test("Il dettaglio di dns-sd -L dà host, porta e TXT")
    func dettaglioDnsSd() throws {
        let output = """
        Lookup Brother MFC-9140CDN._scanner._tcp.local.
        DATE: ---Fri 11 Dec 2026---
        10:00:00.000  ...STARTING...
        10:00:00.200  Brother\\032MFC-9140CDN._scanner._tcp.local. can be reached at BRN30055C4D3DCF.local.:54921 (interface 4)
         button=T feeder=T flatbed=T
        """
        let risolto = try #require(DnsSdParser.risoluzione(daDettaglio: output))
        #expect(risolto.host == "BRN30055C4D3DCF.local")
        #expect(risolto.porta == 54921)
        #expect(risolto.txt == "button=T feeder=T flatbed=T")
        #expect(DnsSdParser.risoluzione(daDettaglio: "Lookup X._scanner._tcp.local.\n") == nil)
    }

    @Test("La cartella predefinita sta sul Desktop con data e ora")
    func cartellaPredefinita() {
        let cartella = Diagnosi.cartellaDiUscita(opzioni: Opzioni(), adesso: Date(timeIntervalSince1970: 0))
        #expect(cartella.deletingLastPathComponent().lastPathComponent == "Desktop")
        #expect(cartella.lastPathComponent.hasPrefix("MascaScan-diagnostica-19"))
        var opzioni = Opzioni()
        opzioni.uscita = "/tmp/prova"
        #expect(Diagnosi.cartellaDiUscita(opzioni: opzioni, adesso: Date()).path == "/tmp/prova")
    }

    /// Connettore che non raggiunge mai nessuno.
    struct ConnettoreSpento: ByteStreamConnector {
        func connect(host: String, port: Int, timeout: Duration) async throws(ScanError) -> any ByteStream {
            throw .unreachable("prova")
        }
    }

    @Test("Se lo scanner non si raggiunge il codice di uscita è 1 e il riepilogo lo dice in italiano")
    func scannerIrraggiungibile() async throws {
        let cartella = FileManager.default.temporaryDirectory.appendingPathComponent("mascascan-diag-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cartella) }
        var opzioni = Opzioni()
        opzioni.host = "finto.local"
        opzioni.uscita = cartella.path
        opzioni.scansiona = true
        let diagnosi = Diagnosi(opzioni: opzioni, connettore: ConnettoreSpento(), stampa: { _ in })
        #expect(await diagnosi.esegui() == 1)
        let riepilogo = try String(contentsOf: cartella.appendingPathComponent("riepilogo.txt"), encoding: .utf8)
        #expect(riepilogo.contains("Impossibile raggiungere lo scanner (prova)."))
        #expect(riepilogo.contains("Esito: FALLITO"))
        #expect(riepilogo.contains("Registro: \(cartella.path)/registro.txt"))
        let registro = try String(contentsOf: cartella.appendingPathComponent("registro.txt"), encoding: .utf8)
        #expect(registro.contains("connessione a finto.local:54921"))
    }

    /// Scanner Brother finto: saluta, dà la geometria del piano e una pagina JPEG in due record.
    struct ConnettoreFinto: ByteStreamConnector {
        static let jpeg = Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4, 5, 6, 0xFF, 0xD9])

        func connect(host: String, port: Int, timeout: Duration) async throws(ScanError) -> any ByteStream {
            ScriptedByteStream(greeting: Data("+OK 200\r\n".utf8)) { richiesta in
                let byte = [UInt8](richiesta)
                guard byte.count >= 2, byte[0] == 0x1B else { return Data() }
                switch byte[1] {
                case UInt8(ascii: "I"):
                    var corpo = Data("150,150,2,209,1240,291,1718,".utf8)
                    corpo.append(0x00)
                    var risposta = Data([0x00, UInt8(corpo.count & 0xFF), UInt8(corpo.count >> 8)])
                    risposta.append(corpo)
                    return risposta
                case UInt8(ascii: "X"):
                    var risposta = BrotherProtocol.encodeDataRecord(page: 1, lines: 800, payload: Self.jpeg.prefix(6))
                    risposta.append(BrotherProtocol.encodeDataRecord(page: 1, lines: 1718, payload: Self.jpeg.suffix(6)))
                    risposta.append(0x82)
                    risposta.append(Data(repeating: 0, count: BrotherProtocol.endOfPageTrailerLength))
                    risposta.append(0x80)
                    return risposta
                default:
                    return Data()
                }
            }
        }
    }

    @Test("Giro completo contro uno scanner finto: codice 0, pagina salvata e scambio nel registro")
    func giroCompleto() async throws {
        let cartella = FileManager.default.temporaryDirectory.appendingPathComponent("mascascan-diag-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: cartella) }
        var opzioni = Opzioni()
        opzioni.host = "finto.local"
        opzioni.uscita = cartella.path
        opzioni.scansiona = true
        let diagnosi = Diagnosi(opzioni: opzioni, connettore: ConnettoreFinto(), stampa: { _ in })
        #expect(await diagnosi.esegui() == 0)
        let pagina = try Data(contentsOf: cartella.appendingPathComponent("pagina-001.jpg"))
        #expect(pagina == ConnettoreFinto.jpeg)
        let riepilogo = try String(contentsOf: cartella.appendingPathComponent("riepilogo.txt"), encoding: .utf8)
        #expect(riepilogo.contains("Saluto: +OK 200"))
        #expect(riepilogo.contains("sorgente piano"))
        #expect(riepilogo.contains("pagina-001.jpg: 12 byte, 1718 righe, JPEG valido"))
        #expect(riepilogo.contains("Esito: RIUSCITO"))
        let registro = try String(contentsOf: cartella.appendingPathComponent("registro.txt"), encoding: .utf8)
        #expect(registro.contains("2b 4f 4b 20 32 30 30") || registro.contains("2B 4F 4B 20 32 30 30"))
        #expect(registro.contains("Brother: fine lavoro, 1 pagine"))
    }
}
