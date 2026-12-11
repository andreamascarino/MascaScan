import Foundation
import Testing
@testable import MascaScanCore

/// Trasporto di prova che risponde con una funzione e registra le richieste.
actor ClosureTransport: HTTPTransport {
    private let respond: @Sendable (HTTPRequest) -> HTTPResponse
    private(set) var requests: [HTTPRequest] = []

    init(_ respond: @escaping @Sendable (HTTPRequest) -> HTTPResponse) {
        self.respond = respond
    }

    func perform(_ request: HTTPRequest, log: DiagnosticLog?) async throws(ScanError) -> HTTPResponse {
        requests.append(request)
        return respond(request)
    }
}

@Suite("eSCL: client")
struct ESCLClientTests {
    static let host = "HP00110A1B2C3D.local."

    static func client(_ transport: any HTTPTransport, rs: String? = "eSCL", port: Int = 80, tls: Bool = false) throws -> ESCLClient {
        let state = try ESCLEndpointState(endpoint: .network(host: host, port: port, useTLS: tls, resourcePath: rs))
        return ESCLClient(endpoint: state, transport: transport)
    }

    @Test("percorso base normalizzato dal campo rs")
    func percorsoBase() {
        #expect(ESCLPath.normalizeBase(nil) == "/eSCL")
        #expect(ESCLPath.normalizeBase("") == "/eSCL")
        #expect(ESCLPath.normalizeBase("  ") == "/eSCL")
        #expect(ESCLPath.normalizeBase("eSCL") == "/eSCL")
        #expect(ESCLPath.normalizeBase("/eSCL/") == "/eSCL")
        #expect(ESCLPath.normalizeBase("//rs//eSCL//") == "/rs/eSCL")
        #expect(ESCLPath.join("/eSCL/", "/ScannerCapabilities") == "/eSCL/ScannerCapabilities")
        #expect(ESCLPath.join("", "ScanJobs") == "/ScanJobs")
    }

    @Test("endpoint: porta predefinita e rifiuto degli endpoint locali")
    func endpoint() throws {
        let plain = try ESCLEndpointState(endpoint: .network(host: "h", port: 0, useTLS: false, resourcePath: nil))
        #expect(plain.port == 80 && plain.basePath == "/eSCL")
        let tls = try ESCLEndpointState(endpoint: .network(host: "h", port: 0, useTLS: true, resourcePath: "/x/"))
        #expect(tls.port == 443 && tls.basePath == "/x")
        #expect(throws: ScanError.unsupportedSetting("il motore AirScan lavora solo con scanner di rete")) {
            try ESCLEndpointState(endpoint: .local(identifier: "abc"))
        }
    }

    @Test("Location scomposto: assoluto, senza schema, IPv6, relativo")
    func scomposizioneLocation() {
        #expect(ESCLPath.parseLocation("http://192.168.1.5:8080/eSCL/ScanJobs/1") ==
            .init(scheme: "http", host: "192.168.1.5", port: 8080, path: "/eSCL/ScanJobs/1"))
        #expect(ESCLPath.parseLocation("HTTPS://printer.local/x#frammento") ==
            .init(scheme: "https", host: "printer.local", port: nil, path: "/x"))
        #expect(ESCLPath.parseLocation("http://[fe80::1]:631/eSCL") ==
            .init(scheme: "http", host: "fe80::1", port: 631, path: "/eSCL"))
        #expect(ESCLPath.parseLocation("//altro/y") == .init(scheme: nil, host: "altro", port: nil, path: "/y"))
        #expect(ESCLPath.parseLocation("http://utente:pw@h") == .init(scheme: "http", host: "h", port: nil, path: "/"))
        #expect(ESCLPath.parseLocation(" ScanJobs/2 ") == .init(scheme: nil, host: nil, port: nil, path: "ScanJobs/2"))
    }

    @Test("percorso del lavoro da ogni forma di Location, usando solo il percorso")
    func percorsoLavoro() {
        let base = "/eSCL"
        let expected = "/eSCL/ScanJobs/abc"
        for location in [
            "/eSCL/ScanJobs/abc",
            "/eSCL/ScanJobs/abc/",
            "ScanJobs/abc",
            "abc",
            "eSCL/ScanJobs/abc",
            "http://localhost/eSCL/ScanJobs/abc",
            "http://127.0.0.1:80/eSCL/ScanJobs/abc",
            "https://altro-host:443/eSCL/ScanJobs/abc",
            "http://192.168.223.1:8080/eSCL//ScanJobs/abc?x=1",
        ] {
            #expect(ESCLPath.jobPath(fromLocation: location, basePath: base) == expected, "\(location)")
        }
        #expect(ESCLPath.jobPath(fromLocation: "/ScanJobs/7", basePath: base) == "/ScanJobs/7")
        #expect(ESCLPath.jobPath(fromLocation: "", basePath: base) == nil)
        #expect(ESCLPath.jobPath(fromLocation: "http://h/", basePath: base) == nil)
        #expect(ESCLPath.jobPath(fromLocation: "/eSCL/ScanJobs", basePath: base) == nil)
    }

    @Test("tipo dell'immagine riconosciuto dai byte iniziali")
    func tipoImmagine() throws {
        #expect(try ESCLClient.imageType(of: ESCLFixtures.jpeg(1)) == .jpeg)
        #expect(try ESCLClient.imageType(of: ESCLFixtures.png(1)) == .png)
        #expect(try ESCLClient.imageType(of: ESCLFixtures.tiff) == .tiff)
        #expect(try ESCLClient.imageType(of: Data([0x4D, 0x4D, 0x00, 0x2A, 0])) == .tiff)
        #expect(throws: ScanError.protocolViolation("lo scanner ha inviato un PDF invece di un'immagine")) {
            try ESCLClient.imageType(of: ESCLFixtures.pdf)
        }
        #expect(throws: ScanError.protocolViolation("lo scanner ha inviato un'immagine in un formato non riconosciuto")) {
            try ESCLClient.imageType(of: Data("<html>".utf8))
        }
    }

    @Test("reindirizzamento su HTTPS: segue e ricorda l'endpoint")
    func reindirizzamentoHTTPS() async throws {
        let server = FakeESCLServer(config: .init(redirectToHTTPS: true))
        let client = try Self.client(server)
        let caps = try await client.capabilities()
        #expect(caps.makeAndModel == "HP ENVY 6000 series")
        let endpoint = await client.endpoint
        #expect(endpoint == ESCLEndpointState(host: Self.host, port: 443, useTLS: true, basePath: "/eSCL"))
        _ = try await client.status()
        let requests = await server.requests
        #expect(requests.count == 3)
        #expect(requests.map(\.useTLS) == [false, true, true])
        #expect(requests.last?.path == "/eSCL/ScannerStatus")
    }

    @Test("reindirizzamento con POST: stesso metodo e corpo; host locale ignorato")
    func reindirizzamentoPost() async throws {
        let transport = ClosureTransport { request in
            if !request.useTLS {
                return HTTPResponse(status: 307, headers: ["Location": "https://localhost:8443/eSCL/ScanJobs"])
            }
            return HTTPResponse(status: 201, headers: ["Location": "/eSCL/ScanJobs/9"])
        }
        let client = try Self.client(transport)
        let outcome = try await client.createJob(Data("corpo".utf8))
        #expect(outcome == .created(jobPath: "/eSCL/ScanJobs/9"))
        let requests = await transport.requests
        #expect(requests.count == 2)
        #expect(requests[1].method == "POST")
        #expect(requests[1].body == Data("corpo".utf8))
        #expect(requests[1].host == Self.host)
        #expect(requests[1].port == 8443)
        #expect(requests[1].headers["Content-Type"] == "text/xml")
    }

    @Test("reindirizzamento verso un altro percorso base")
    func reindirizzamentoPercorso() async throws {
        let transport = ClosureTransport { request in
            if request.path.hasPrefix("/eSCL/") {
                return HTTPResponse(status: 301, headers: ["Location": "/nuovo/eSCL/ScannerCapabilities"])
            }
            if request.path == "/nuovo/eSCL/ScannerCapabilities" {
                return HTTPResponse(status: 200, body: Data(ESCLFixtures.canonPixma.utf8))
            }
            return HTTPResponse(status: 200, body: Data(ESCLFixtures.idle.utf8))
        }
        let client = try Self.client(transport)
        _ = try await client.capabilities()
        #expect(await client.endpoint.basePath == "/nuovo/eSCL")
        _ = try await client.status()
        #expect(await transport.requests.last?.path == "/nuovo/eSCL/ScannerStatus")
    }

    @Test("più di 3 reindirizzamenti → violazione di protocollo")
    func troppiReindirizzamenti() async throws {
        let transport = ClosureTransport { _ in HTTPResponse(status: 302, headers: ["Location": "/eSCL/ScannerCapabilities"]) }
        let client = try Self.client(transport)
        await #expect(throws: ScanError.protocolViolation("troppi reindirizzamenti dallo scanner")) {
            try await client.capabilities()
        }
        #expect(await transport.requests.count == 4)
    }

    @Test("401 e 403 → irraggiungibile con spiegazione")
    func nonAutorizzato() async throws {
        for status in [401, 403] {
            let transport = ClosureTransport { _ in HTTPResponse(status: status) }
            let client = try Self.client(transport)
            do {
                _ = try await client.capabilities()
                Issue.record("doveva fallire")
            } catch {
                guard case let .unreachable(detail) = error else {
                    Issue.record("errore inatteso \(error)")
                    continue
                }
                #expect(detail.contains("HTTP \(status)"))
                #expect(detail.contains("impostazioni dello scanner"))
            }
        }
    }

    @Test("percorso annunciato non standard: 404 e nuovo tentativo su /eSCL")
    func ripiegoPercorso() async throws {
        let server = FakeESCLServer()
        let client = try Self.client(server, rs: "rs-sbagliato/")
        _ = try await client.capabilities()
        #expect(await server.paths() == ["/rs-sbagliato/ScannerCapabilities", "/eSCL/ScannerCapabilities"])
        #expect(await client.endpoint.basePath == "/eSCL")
    }

    @Test("percorso annunciato non standard e corretto: usato così com'è")
    func percorsoNonStandard() async throws {
        let server = FakeESCLServer(config: .init(resourcePath: "/rs/eSCL"))
        let client = try Self.client(server, rs: "/rs/eSCL/")
        _ = try await client.capabilities()
        #expect(await server.paths() == ["/rs/eSCL/ScannerCapabilities"])
    }

    @Test("esiti di creazione e NextDocument secondo lo stato HTTP")
    func esitiHTTP() async throws {
        let transport = ClosureTransport { request in
            switch request.path {
            case "/eSCL/ScanJobs": HTTPResponse(status: 503, headers: ["Retry-After": "7"])
            case "/eSCL/ScanJobs/1/NextDocument": HTTPResponse(status: 410)
            case "/eSCL/ScanJobs/2/NextDocument": HTTPResponse(status: 503)
            case "/eSCL/ScanJobs/3/NextDocument": HTTPResponse(status: 200)
            default: HTTPResponse(status: 500)
            }
        }
        let client = try Self.client(transport)
        #expect(try await client.createJob(Data()) == .busy(retryAfter: .seconds(7)))
        #expect(try await client.nextDocument(jobPath: "/eSCL/ScanJobs/1") == .finished(status: 410))
        #expect(try await client.nextDocument(jobPath: "/eSCL/ScanJobs/2/") == .notReady(retryAfter: nil))
        await #expect(throws: ScanError.protocolViolation("lo scanner ha inviato una pagina vuota")) {
            try await client.nextDocument(jobPath: "/eSCL/ScanJobs/3")
        }
        await #expect(throws: ScanError.protocolViolation("errore nello scaricare la pagina (HTTP 500)")) {
            try await client.nextDocument(jobPath: "/eSCL/ScanJobs/4")
        }
        #expect(try await client.deleteJob(jobPath: "/eSCL/ScanJobs/1") == 500)
    }
}
