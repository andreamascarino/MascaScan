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
        opzioni.protocollo = .brother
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
        opzioni.protocollo = .brother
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

    // MARK: - Nuove opzioni

    @Test("Le opzioni eSCL si leggono e gli errori sono in italiano")
    func opzioniESCL() throws {
        let o = try Argomenti.analizza(["--protocollo", "escl", "--host", "hp.local", "--tls", "--percorso", "scan", "--porta", "8443"])
        #expect(o.protocollo == .escl && o.tls && o.percorso == "scan" && o.porta == 8443)
        #expect(try Argomenti.analizza([]).protocollo == .tutti)
        #expect(throws: ErroreArgomenti(messaggio: "Protocollo non valido: xyz (escl, brother o tutti).")) { try Argomenti.analizza(["--protocollo", "xyz"]) }
        #expect(throws: ErroreArgomenti(messaggio: "Manca il valore dopo --percorso.")) { try Argomenti.analizza(["--percorso"]) }
        #expect(Argomenti.uso.contains("--protocollo"))
    }

    @Test("Il TXT di dns-sd si scompone anche con valori che contengono spazi")
    func coppieTXT() {
        let c = DnsSdParser.coppieTXT("txtvers=1 ty=HP ENVY 6000 series rs=eSCL UUID=abc pdl=image/jpeg,application/pdf")
        #expect(c.map(\.chiave) == ["txtvers", "ty", "rs", "UUID", "pdl"])
        #expect(c[1].valore == "HP ENVY 6000 series")
    }

    // MARK: - Diagnosi eSCL con trasporto finto

    static let capabilitiesXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
    <pwg:Version>2.63</pwg:Version><pwg:MakeAndModel>HP ENVY 6000 series</pwg:MakeAndModel>
    <scan:Platen><scan:PlatenInputCaps>
    <scan:MinWidth>8</scan:MinWidth><scan:MaxWidth>2550</scan:MaxWidth><scan:MinHeight>8</scan:MinHeight><scan:MaxHeight>3508</scan:MaxHeight>
    <scan:SettingProfiles><scan:SettingProfile>
    <scan:ColorModes><scan:ColorMode>Grayscale8</scan:ColorMode><scan:ColorMode>RGB24</scan:ColorMode></scan:ColorModes>
    <scan:DocumentFormats><pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat></scan:DocumentFormats>
    <scan:SupportedResolutions><scan:DiscreteResolutions>
    <scan:DiscreteResolution><scan:XResolution>150</scan:XResolution><scan:YResolution>150</scan:YResolution></scan:DiscreteResolution>
    <scan:DiscreteResolution><scan:XResolution>300</scan:XResolution><scan:YResolution>300</scan:YResolution></scan:DiscreteResolution>
    </scan:DiscreteResolutions></scan:SupportedResolutions>
    </scan:SettingProfile></scan:SettingProfiles>
    </scan:PlatenInputCaps></scan:Platen>
    </scan:ScannerCapabilities>
    """

    static let statusXML = """
    <?xml version="1.0" encoding="UTF-8"?>
    <scan:ScannerStatus xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">
    <pwg:Version>2.63</pwg:Version><pwg:State>Idle</pwg:State><scan:Jobs></scan:Jobs>
    </scan:ScannerStatus>
    """

    /// Scanner eSCL finto: HTTP risponde, HTTPS (se `httpsRotto`) dà errore di rete.
    actor TrasportoFinto: HTTPTransport {
        let httpsRotto: Bool
        var pagineServite = 0
        var richieste: [String] = []
        init(httpsRotto: Bool = false) { self.httpsRotto = httpsRotto }

        func perform(_ request: HTTPRequest, log: DiagnosticLog?) async throws(ScanError) -> HTTPResponse {
            richieste.append("\(request.method) \(request.useTLS ? "https" : "http") \(request.path)")
            if request.useTLS && httpsRotto { throw .unreachable("TLS rifiutato") }
            let xml = ["Content-Type": "text/xml"]
            switch (request.method, request.path) {
            case ("GET", "/eSCL/ScannerCapabilities"): return HTTPResponse(status: 200, headers: xml, body: Data(DiagTests.capabilitiesXML.utf8))
            case ("GET", "/eSCL/ScannerStatus"): return HTTPResponse(status: 200, headers: xml, body: Data(DiagTests.statusXML.utf8))
            case ("POST", "/eSCL/ScanJobs"): return HTTPResponse(status: 201, headers: ["Location": "/eSCL/ScanJobs/1"])
            case ("GET", "/eSCL/ScanJobs/1/NextDocument"):
                if pagineServite == 0 {
                    pagineServite = 1
                    return HTTPResponse(status: 200, body: Data([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 0xFF, 0xD9]))
                }
                return HTTPResponse(status: 404)
            default: return HTTPResponse(status: 404)
            }
        }
    }

    struct FonteFinta: FonteServizi {
        var servizi: [ServizioTrovato]
        func scopri(attesa: Double, log: DiagnosticLog) async -> EsitoScoperta { EsitoScoperta(servizi: servizi) }
    }

    static func cartellaTemp() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mascascan-diag-\(UUID().uuidString)")
    }

    static let politicaVeloce = ESCLRetryPolicy(busyStateDelay: .zero, createJobDelay: .zero, nextDocumentDelay: .zero, feederPageDelay: .zero)

    static func serviziHP() -> [ServizioTrovato] {
        let txt = "txtvers=1 ty=HP ENVY 6000 series rs=eSCL UUID=1c852a4d is=platen pdl=image/jpeg"
        return [
            ServizioTrovato(tipo: "_uscan._tcp", nome: "HP ENVY 6000", dominio: "local.", host: "hp.local", porta: 80, txt: txt),
            ServizioTrovato(tipo: "_uscans._tcp", nome: "HP ENVY 6000", dominio: "local.", host: "hp.local", porta: 443, txt: txt),
        ]
    }

    @Test("Diagnosi eSCL: XML salvati, riassunto con sorgenti e risoluzioni, pagina salvata, codice 0")
    func diagnosiESCLCompleta() async throws {
        let cartella = Self.cartellaTemp()
        defer { try? FileManager.default.removeItem(at: cartella) }
        var o = Opzioni()
        o.uscita = cartella.path
        o.scansiona = true
        var uscita: [String] = []
        let d = Diagnosi(opzioni: o, connettore: ConnettoreSpento(), trasporto: TrasportoFinto(), fonte: FonteFinta(servizi: Self.serviziHP()), politica: Self.politicaVeloce, stampa: { uscita.append($0) })
        #expect(await d.esegui() == 0)
        for nome in ["capabilities-http.xml", "capabilities-https.xml", "status-http.xml", "status-https.xml", "escl-pagina-1.jpg"] {
            #expect(FileManager.default.fileExists(atPath: cartella.appendingPathComponent(nome).path), "manca \(nome)")
        }
        let testo = uscita.joined(separator: "\n")
        #expect(testo.contains("Modello: HP ENVY 6000 series"))
        #expect(testo.contains("Piano:"))
        #expect(testo.contains("2550 × 3508"))
        #expect(testo.contains("risoluzioni: 150, 300 DPI"))
        #expect(testo.contains("modi colore: Grayscale8, RGB24"))
        #expect(testo.contains("ty = HP ENVY 6000 series"))
        #expect(testo.contains("Stato: Idle"))
        #expect(testo.contains("OK        eSCL «HP ENVY 6000» http: scansione"))
        #expect(testo.contains("Esito: RIUSCITO"))
        let registro = try String(contentsOf: cartella.appendingPathComponent("registro.txt"), encoding: .utf8)
        #expect(registro.contains("eSCL: GET http://hp.local:80/eSCL/ScannerCapabilities"))
        #expect(registro.contains("scambio HTTP della scansione eSCL"))
    }

    @Test("Un endpoint eSCL fallito non ferma l'altro: errore annotato, codice 1, XML dell'altro salvati")
    func endpointFallito() async throws {
        let cartella = Self.cartellaTemp()
        defer { try? FileManager.default.removeItem(at: cartella) }
        var o = Opzioni()
        o.uscita = cartella.path
        o.protocollo = .escl
        var uscita: [String] = []
        let d = Diagnosi(opzioni: o, connettore: ConnettoreSpento(), trasporto: TrasportoFinto(httpsRotto: true), fonte: FonteFinta(servizi: Self.serviziHP()), politica: Self.politicaVeloce, stampa: { uscita.append($0) })
        #expect(await d.esegui() == 1)
        #expect(FileManager.default.fileExists(atPath: cartella.appendingPathComponent("capabilities-http.xml").path))
        #expect(!FileManager.default.fileExists(atPath: cartella.appendingPathComponent("capabilities-https.xml").path))
        let testo = uscita.joined(separator: "\n")
        #expect(testo.contains("FALLITO   eSCL «HP ENVY 6000» https: ScannerCapabilities"))
        #expect(testo.contains("OK        eSCL «HP ENVY 6000» http: ScannerStatus"))
        #expect(testo.contains("Impossibile raggiungere lo scanner (TLS rifiutato)."))
    }

    @Test("Senza scanner in rete il codice di uscita è 3, per qualunque protocollo")
    func nessunoScanner() async {
        for protocollo in [ProtocolloDiag.tutti, .escl, .brother] {
            let cartella = Self.cartellaTemp()
            var o = Opzioni()
            o.uscita = cartella.path
            o.protocollo = protocollo
            let d = Diagnosi(opzioni: o, connettore: ConnettoreSpento(), trasporto: TrasportoFinto(), fonte: FonteFinta(servizi: []), stampa: { _ in })
            #expect(await d.esegui() == 3)
            try? FileManager.default.removeItem(at: cartella)
        }
    }

    @Test("Con --host e «tutti» uno scanner solo Brother non fa fallire il giro per l'eSCL assente")
    func hostSoloBrother() async {
        let cartella = Self.cartellaTemp()
        defer { try? FileManager.default.removeItem(at: cartella) }
        var o = Opzioni()
        o.host = "finto.local"
        o.uscita = cartella.path
        // Nessun trasporto: l'eSCL non risponde; il Brother finto sì.
        let d = Diagnosi(opzioni: o, connettore: ConnettoreFinto(), fonte: FonteFinta(servizi: []), stampa: { _ in })
        #expect(await d.esegui() == 0)
    }
}
