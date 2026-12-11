import Foundation
import Testing
@testable import MascaScanCore

// MARK: - Doppioni di prova

/// Ciò che il connettore finto ha visto.
private actor Chiamate {
    struct Voce: Equatable { var host: String; var port: Int; var useTLS: Bool }
    private(set) var voci: [Voce] = []
    func aggiungi(_ voce: Voce) { voci.append(voce) }
}

private struct ConnettoreFinto: SecureByteStreamConnector {
    let stream: any ByteStream
    let chiamate = Chiamate()

    func connect(host: String, port: Int, useTLS: Bool, timeout: Duration) async throws(ScanError) -> any ByteStream {
        await chiamate.aggiungi(.init(host: host, port: port, useTLS: useTLS))
        return stream
    }
}

/// Serve un pezzo alla volta a ogni `receive`, poi simula la chiusura. Registra ciò che riceve.
private actor FlussoAPezzi: ByteStream {
    private var pezzi: [Data]
    private(set) var inviati = Data()
    private(set) var chiuso = false

    init(_ pezzi: [Data]) { self.pezzi = pezzi }

    func send(_ data: Data) async throws(ScanError) { inviati.append(data) }

    func receive(maxLength: Int) async throws(ScanError) -> Data {
        guard !chiuso, !pezzi.isEmpty else { return Data() }
        var primo = pezzi.removeFirst()
        if primo.count > maxLength {
            pezzi.insert(Data(primo.dropFirst(maxLength)), at: 0)
            primo = Data(primo.prefix(maxLength))
        }
        return primo
    }

    func close() async { chiuso = true }
}

/// Flusso che non risponde mai: `receive` resta in attesa finché non lo si chiude.
private final class FlussoSordo: ByteStream, @unchecked Sendable {
    private let lock = NSLock()
    private var attesa: CheckedContinuation<Data, Never>?
    private var chiuso = false

    func send(_ data: Data) async throws(ScanError) {}

    func receive(maxLength: Int) async throws(ScanError) -> Data {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data, Never>) in
            let subito = lock.withLock {
                if chiuso { return true }
                attesa = continuation
                return false
            }
            if subito { continuation.resume(returning: Data()) }
        }
    }

    func close() async {
        let pendente = lock.withLock {
            chiuso = true
            let a = attesa
            attesa = nil
            return a
        }
        pendente?.resume(returning: Data())
    }

    var èChiuso: Bool { lock.withLock { chiuso } }
}

private func bytes(_ testo: String) -> Data { Data(testo.utf8) }

private func richiesta(
    _ metodo: String = "GET", host: String = "scanner.local", porta: Int = 80, tls: Bool = false,
    percorso: String = "/eSCL/ScannerCapabilities", intestazioni: [String: String] = [:],
    corpo: Data = Data(), timeout: Duration = .seconds(5)
) -> HTTPRequest {
    HTTPRequest(method: metodo, host: host, port: porta, useTLS: tls, path: percorso,
                headers: intestazioni, body: corpo, timeout: timeout)
}

private func client(_ flusso: any ByteStream) -> (HTTPClient, ConnettoreFinto) {
    let connettore = ConnettoreFinto(stream: flusso)
    return (HTTPClient(connector: connettore), connettore)
}

private func rispondi(_ risposta: String) -> ScriptedByteStream {
    ScriptedByteStream(greeting: bytes(risposta)) { _ in Data() }
}

// MARK: - Test

@Suite("Client HTTP")
struct HTTPClientTests {
    @Test("GET: byte esatti della richiesta")
    func richiestaGet() async throws {
        let flusso = rispondi("HTTP/1.1 200 OK\r\nContent-Length: 2\r\n\r\nok")
        let (http, _) = client(flusso)
        let risposta = try await http.perform(richiesta(intestazioni: ["Accept": "text/xml"]), log: nil)
        #expect(risposta.status == 200)
        #expect(risposta.body == bytes("ok"))
        let inviato = await flusso.sentData.reduce(Data(), +)
        #expect(inviato == bytes(
            "GET /eSCL/ScannerCapabilities HTTP/1.1\r\nHost: scanner.local\r\nUser-Agent: MascaScan\r\nConnection: close\r\nAccept: text/xml\r\n\r\n"
        ))
    }

    @Test("POST con corpo: Content-Length e byte esatti; le intestazioni riservate del chiamante vengono ignorate")
    func richiestaPost() async throws {
        let flusso = rispondi("HTTP/1.1 201 Created\r\nContent-Length: 0\r\n\r\n")
        let (http, _) = client(flusso)
        let corpo = bytes("<xml/>")
        let r = richiesta("POST", percorso: "/eSCL/ScanJobs",
                          intestazioni: ["Content-Type": "text/xml", "content-length": "999", "Host": "altro"],
                          corpo: corpo)
        _ = try await http.perform(r, log: nil)
        let inviato = await flusso.sentData.reduce(Data(), +)
        #expect(inviato == bytes(
            "POST /eSCL/ScanJobs HTTP/1.1\r\nHost: scanner.local\r\nUser-Agent: MascaScan\r\nAccept: */*\r\nConnection: close\r\nContent-Length: 6\r\nContent-Type: text/xml\r\n\r\n<xml/>"
        ))
    }

    @Test("POST senza corpo manda Content-Length 0; GET non lo manda")
    func contentLengthZero() async throws {
        let flusso = rispondi("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        let (http, _) = client(flusso)
        _ = try await http.perform(richiesta("POST"), log: nil)
        let inviato = String(decoding: await flusso.sentData.reduce(Data(), +), as: UTF8.self)
        #expect(inviato.contains("Content-Length: 0\r\n"))
    }

    @Test("Il chiamante può sostituire User-Agent e Accept")
    func intestazioniChiamanteVincono() async throws {
        let flusso = rispondi("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        let (http, _) = client(flusso)
        _ = try await http.perform(richiesta(intestazioni: ["user-agent": "Prova/1", "ACCEPT": "image/jpeg"]), log: nil)
        let inviato = String(decoding: await flusso.sentData.reduce(Data(), +), as: UTF8.self)
        #expect(inviato.contains("user-agent: Prova/1"))
        #expect(!inviato.contains("User-Agent: MascaScan"))
        #expect(!inviato.contains("Accept: */*"))
    }

    @Test("Corpo con Content-Length")
    func contentLength() async throws {
        let (http, _) = client(rispondi("HTTP/1.1 200 OK\r\nContent-Type: text/xml\r\nContent-Length: 5\r\n\r\nhello-extra"))
        let r = try await http.perform(richiesta(), log: nil)
        #expect(r.body == bytes("hello"))
        #expect(r.header("Content-Type") == "text/xml")
    }

    @Test("Chunked con pezzi da 1 byte, estensioni e trailer")
    func chunkedSpezzato() async throws {
        let testo = "HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n5;nome=valore\r\nhello\r\n6\r\n mondo\r\n0\r\nX-Trailer: 1\r\n\r\n"
        let pezzi = bytes(testo).map { Data([$0]) }
        let (http, _) = client(FlussoAPezzi(pezzi))
        let r = try await http.perform(richiesta(), log: nil)
        #expect(r.status == 200)
        #expect(r.body == bytes("hello mondo"))
    }

    @Test("Chunked con dimensioni esadecimali maiuscole")
    func chunkedEsadecimale() async throws {
        let (http, _) = client(rispondi("HTTP/1.1 200 OK\r\nTransfer-Encoding: Chunked\r\n\r\nA\r\n0123456789\r\n0\r\n\r\n"))
        let r = try await http.perform(richiesta(), log: nil)
        #expect(r.body == bytes("0123456789"))
    }

    @Test("Corpo fino alla chiusura della connessione")
    func finoAChiusura() async throws {
        let (http, _) = client(FlussoAPezzi([bytes("HTTP/1.0 200 OK\r\n\r\nuno"), bytes("due")]))
        let r = try await http.perform(richiesta(), log: nil)
        #expect(r.body == bytes("unodue"))
    }

    @Test("100 Continue seguito da 201 con Location")
    func continueEPoi201() async throws {
        let (http, _) = client(rispondi(
            "HTTP/1.1 100 Continue\r\n\r\nHTTP/1.1 201 Created\r\nLocation: http://scanner.local/eSCL/ScanJobs/42\r\nContent-Length: 0\r\n\r\n"
        ))
        let r = try await http.perform(richiesta("POST", corpo: bytes("x")), log: nil)
        #expect(r.status == 201)
        #expect(r.header("location") == "http://scanner.local/eSCL/ScanJobs/42")
    }

    @Test("Intestazioni con maiuscole miste, spazi, duplicate e righe continuate")
    func intestazioniTolleranti() async throws {
        let (http, _) = client(rispondi(
            "HTTP/1.1 200\r\nCoNtEnT-tYpE:   text/xml  \r\nSet-Cookie: a=1\r\nset-cookie: b=2\r\nX-Lunga: uno\r\n  due\r\nSenzaDuePunti\r\nContent-Length: 0\r\n\r\n"
        ))
        let r = try await http.perform(richiesta(), log: nil)
        #expect(r.status == 200)
        #expect(r.header("content-type") == "text/xml")
        #expect(r.header("Set-Cookie") == "a=1, b=2")
        #expect(r.header("x-lunga") == "uno due")
    }

    @Test("503 con Retry-After è una risposta, non un errore")
    func risposta503() async throws {
        let (http, _) = client(rispondi("HTTP/1.1 503 Service Unavailable\r\nRetry-After: 5\r\nContent-Length: 0\r\n\r\n"))
        let r = try await http.perform(richiesta(), log: nil)
        #expect(r.status == 503)
        #expect(r.header("retry-after") == "5")
    }

    @Test("HEAD, 204 e 304 non hanno corpo")
    func senzaCorpo() async throws {
        for (metodo, riga) in [("HEAD", "200 OK"), ("GET", "204 No Content"), ("GET", "304 Not Modified")] {
            let (http, _) = client(rispondi("HTTP/1.1 \(riga)\r\nContent-Length: 10\r\n\r\n"))
            let r = try await http.perform(richiesta(metodo), log: nil)
            #expect(r.body.isEmpty)
        }
    }

    @Test("Corpo troncato rispetto a Content-Length: unreachable")
    func corpoTroncato() async {
        let (http, _) = client(rispondi("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nsolo-poco"))
        await #expect(throws: ScanError.self) {
            _ = try await http.perform(richiesta(), log: nil)
        }
        do throws(ScanError) {
            _ = try await client(rispondi("HTTP/1.1 200 OK\r\nContent-Length: 100\r\n\r\nxx")).0.perform(richiesta(), log: nil)
            Issue.record("doveva fallire")
        } catch {
            guard case .unreachable = error else { Issue.record("errore inatteso: \(error)"); return }
        }
    }

    @Test("Chunk incompleto: unreachable")
    func chunkIncompleto() async {
        do throws(ScanError) {
            _ = try await client(rispondi("HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\n\r\n10\r\nabc"))
                .0.perform(richiesta(), log: nil)
            Issue.record("doveva fallire")
        } catch {
            guard case .unreachable = error else { Issue.record("errore inatteso: \(error)"); return }
        }
    }

    @Test("Riga di stato spazzatura: protocolViolation")
    func statoSpazzatura() async {
        for testo in ["<html>non sono HTTP</html>\r\n\r\n", "HTTP/1.1 abc OK\r\n\r\n", "SSH-2.0-OpenSSH\r\n\r\n"] {
            do throws(ScanError) {
                _ = try await client(rispondi(testo)).0.perform(richiesta(), log: nil)
                Issue.record("doveva fallire: \(testo)")
            } catch {
                guard case .protocolViolation = error else { Issue.record("errore inatteso: \(error)"); continue }
            }
        }
    }

    @Test("Content-Length oltre il limite: protocolViolation")
    func corpoTroppoGrande() async {
        do throws(ScanError) {
            _ = try await client(rispondi("HTTP/1.1 200 OK\r\nContent-Length: 999999999999\r\n\r\n"))
                .0.perform(richiesta(), log: nil)
            Issue.record("doveva fallire")
        } catch {
            guard case .protocolViolation = error else { Issue.record("errore inatteso: \(error)"); return }
        }
    }

    @Test("Blocco intestazioni oltre 64 KB: protocolViolation")
    func intestazioniTroppoLunghe() async {
        var testo = "HTTP/1.1 200 OK\r\n"
        for i in 0..<1500 { testo += "X-\(i): \(String(repeating: "a", count: 60))\r\n" }
        testo += "\r\n"
        do throws(ScanError) {
            _ = try await client(rispondi(testo)).0.perform(richiesta(), log: nil)
            Issue.record("doveva fallire")
        } catch {
            guard case .protocolViolation = error else { Issue.record("errore inatteso: \(error)"); return }
        }
    }

    @Test("Timeout: flusso che non risponde mai, poi chiuso")
    func timeoutSuFlussoSordo() async {
        let sordo = FlussoSordo()
        let (http, _) = client(sordo)
        do throws(ScanError) {
            _ = try await http.perform(richiesta(timeout: .milliseconds(150)), log: nil)
            Issue.record("doveva scadere")
        } catch {
            #expect(error == .timeout)
        }
        #expect(sordo.èChiuso)
    }

    @Test("Annullamento del task: cancelled e flusso chiuso")
    func annullamento() async {
        let sordo = FlussoSordo()
        let (http, _) = client(sordo)
        let compito = Task { () -> ScanError? in
            do throws(ScanError) {
                _ = try await http.perform(richiesta(timeout: .seconds(30)), log: nil)
                return nil
            } catch {
                return error
            }
        }
        try? await Task.sleep(for: .milliseconds(100))
        compito.cancel()
        let esito = await compito.value
        #expect(esito == .cancelled)
        #expect(sordo.èChiuso)
    }

    @Test("Il flusso viene chiuso a fine scambio")
    func flussoChiuso() async throws {
        let flusso = FlussoAPezzi([bytes("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")])
        let (http, _) = client(flusso)
        _ = try await http.perform(richiesta(), log: nil)
        #expect(await flusso.chiuso)
    }

    @Test("useTLS, host e porta arrivano al connettore")
    func parametriAlConnettore() async throws {
        let (http, connettore) = client(rispondi("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n"))
        _ = try await http.perform(richiesta(host: "192.168.1.20", porta: 443, tls: true), log: nil)
        #expect(await connettore.chiamate.voci == [.init(host: "192.168.1.20", port: 443, useTLS: true)])
    }

    @Test("Host: porta omessa se standard, presente se diversa")
    func hostConPorta() async throws {
        let casi: [(Int, Bool, String)] = [(80, false, "Host: s.local\r\n"), (443, true, "Host: s.local\r\n"),
                                           (8080, false, "Host: s.local:8080\r\n"), (80, true, "Host: s.local:80\r\n"),
                                           (443, false, "Host: s.local:443\r\n")]
        for (porta, tls, atteso) in casi {
            let flusso = rispondi("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
            _ = try await client(flusso).0.perform(richiesta(host: "s.local", porta: porta, tls: tls), log: nil)
            let inviato = String(decoding: await flusso.sentData.reduce(Data(), +), as: UTF8.self)
            #expect(inviato.contains(atteso), "porta \(porta) tls \(tls)")
        }
    }

    @Test("Host con IPv6 letterale tra parentesi quadre; al connettore va senza")
    func hostIPv6() async throws {
        let flusso = rispondi("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        let (http, connettore) = client(flusso)
        _ = try await http.perform(richiesta(host: "fe80::1", porta: 8080), log: nil)
        let inviato = String(decoding: await flusso.sentData.reduce(Data(), +), as: UTF8.self)
        #expect(inviato.contains("Host: [fe80::1]:8080\r\n"))
        #expect(await connettore.chiamate.voci.first?.host == "fe80::1")

        let flusso2 = rispondi("HTTP/1.1 200 OK\r\nContent-Length: 0\r\n\r\n")
        _ = try await client(flusso2).0.perform(richiesta(host: "fe80::1", porta: 80), log: nil)
        let inviato2 = String(decoding: await flusso2.sentData.reduce(Data(), +), as: UTF8.self)
        #expect(inviato2.contains("Host: [fe80::1]\r\n"))
    }

    @Test("Registro diagnostico: note e byte grezzi")
    func registro() async throws {
        let log = DiagnosticLog()
        let (http, _) = client(rispondi("HTTP/1.1 200 OK\r\nContent-Type: text/xml\r\nContent-Length: 2\r\n\r\nok"))
        _ = try await http.perform(richiesta(porta: 8080), log: log)
        let testo = await log.text
        #expect(testo.contains("HTTP >> GET http://scanner.local:8080/eSCL/ScannerCapabilities"))
        #expect(testo.contains("HTTP << 200 (2 byte, text/xml)"))
        #expect(testo.contains(">> HTTP richiesta"))
        #expect(testo.contains("<<"))
    }
}
