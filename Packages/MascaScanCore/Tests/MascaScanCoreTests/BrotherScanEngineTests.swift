import Foundation
import Testing
@testable import MascaScanCore

@Suite("Motore Brother")
struct BrotherScanEngineTests {
    static let device = BrotherScanEngine.device(
        serviceName: "Brother MFC-9140CDN",
        host: "BRN30055C4D3DCF.local.",
        port: 54921,
        txt: ["button": "T", "feeder": "T", "flatbed": "T"]
    )

    static func engine(_ connector: FakeConnector, diagnostics: DiagnosticSession? = nil) -> BrotherScanEngine {
        BrotherScanEngine(connector: connector, browser: nil, diagnostics: diagnostics, attempts: 3, retryDelay: .milliseconds(1))
    }

    static func collect(_ stream: AsyncThrowingStream<ScanEvent, any Error>) async -> (events: [ScanEvent], error: ScanError?) {
        var events: [ScanEvent] = []
        do {
            for try await event in stream { events.append(event) }
            return (events, nil)
        } catch let error as ScanError {
            return (events, error)
        } catch {
            return (events, .io(String(describing: error)))
        }
    }

    static func pages(_ events: [ScanEvent]) -> [ScannedPage] {
        events.compactMap { if case let .page(p) = $0 { p } else { nil } }
    }

    @Test("dispositivo dai dati Bonjour: id, chiave fisica e indizi")
    func dispositivo() {
        let d = Self.device
        #expect(d.id == ScannerID("brother:Brother MFC-9140CDN"))
        #expect(d.physicalKey == "brn30055c4d3dcf")
        #expect(d.protocolKind == .brother)
        #expect(d.hints == SourceHints(flatbed: true, feeder: true, button: true))
        #expect(d.endpoint == .network(host: "BRN30055C4D3DCF.local.", port: 54921, useTLS: false, resourcePath: nil))
        let withModel = BrotherScanEngine.device(serviceName: "x", host: "h", port: 0, txt: ["ty": "Brother MFC-9140CDN", "feeder": "F"])
        #expect(withModel.model == "Brother MFC-9140CDN")
        #expect(withModel.hints.feeder == false)
        #expect(withModel.endpoint == .network(host: "h", port: 54921, useTLS: false, resourcePath: nil))
    }

    @Test("capacità ricavate dai TXT senza connessione")
    func capacita() async throws {
        let connector = FakeConnector()
        let engine = Self.engine(connector)
        let caps = try await engine.capabilities(of: Self.device)
        #expect(caps.sources == [.flatbed, .feeder])
        #expect(caps.resolutions == [100, 150, 200, 300, 600])
        #expect(caps.colorModes == ColorMode.allCases)
        var onlyFlatbed = Self.device
        onlyFlatbed.hints = SourceHints(flatbed: true, feeder: false)
        #expect(try await engine.capabilities(of: onlyFlatbed).sources == [.flatbed])
        #expect(await connector.attempts == 0)
    }

    @Test("scoperta inoltrata dal browser")
    func scoperta() async {
        let engine = BrotherScanEngine(connector: FakeConnector(), browser: FakeBrotherBrowser(scripted: [.appeared(Self.device)]))
        var events: [DiscoveryEvent] = []
        for await event in engine.discoveryEvents() { events.append(event) }
        #expect(events == [.appeared(Self.device)])
        let senzaBrowser = BrotherScanEngine(connector: FakeConnector(), browser: nil)
        var count = 0
        for await _ in senzaBrowser.discoveryEvents() { count += 1 }
        #expect(count == 0)
    }

    @Test("scansione dal piano: una pagina JPEG")
    func scansionePiano() async {
        let jpeg = FakeBrotherServer.fakeJPEG(size: 2000, seed: 3)
        var server = FakeBrotherServer()
        server.pages = [.init(jpeg: jpeg, lines: 3437)]
        let engine = Self.engine(FakeConnector(server: server))
        let result = await Self.collect(engine.scan(Self.device, settings: ScanSettings(source: .flatbed, resolution: 300)))
        #expect(result.error == nil)
        let pages = Self.pages(result.events)
        #expect(pages.count == 1)
        #expect(pages.first?.image == .encoded(jpeg, .jpeg))
        #expect(pages.first?.resolution == 300)
        #expect(pages.first?.validLineCount == nil)
        #expect(result.events.last == .finished(pageCount: 1))
    }

    @Test("ADF richiesto ma vuoto: l'interrogazione dice piano")
    func adfVuoto() async {
        let engine = Self.engine(FakeConnector())
        let result = await Self.collect(engine.scan(Self.device, settings: ScanSettings(source: .feeder)))
        #expect(result.error == .feederEmpty)
    }

    @Test("piano richiesto con carta nell'ADF: acquisisce dall'ADF e lo dice")
    func pianoConCartaNellADF() async {
        var server = FakeBrotherServer()
        server.geometry = FakeBrotherServer.feeder150
        server.pages = [.init(jpeg: FakeBrotherServer.fakeJPEG(size: 600, seed: 1), lines: 1650),
                        .init(jpeg: FakeBrotherServer.fakeJPEG(size: 600, seed: 2), lines: 1640)]
        let engine = Self.engine(FakeConnector(server: server))
        let result = await Self.collect(engine.scan(Self.device, settings: ScanSettings(source: .flatbed, resolution: 150)))
        #expect(result.error == nil)
        let pages = Self.pages(result.events)
        #expect(pages.map(\.validLineCount) == [1650, 1640])
        #expect(pages.map(\.index) == [0, 1])
        #expect(result.events.contains { event in
            if case let .progress(_, message) = event { message.contains("alimentatore") } else { false }
        })
        #expect(result.events.last == .finished(pageCount: 2))
    }

    @Test("nuovi tentativi per occupato e irraggiungibile, poi riesce")
    func nuoviTentativi() async {
        let connector = FakeConnector(failures: [.busy, .unreachable("rifiutata")])
        let result = await Self.collect(Self.engine(connector).scan(Self.device, settings: ScanSettings()))
        #expect(result.error == nil)
        #expect(await connector.attempts == 3)
    }

    @Test("saluto -NG ripetuto: dopo tre tentativi resta occupato")
    func semprOccupato() async {
        var server = FakeBrotherServer()
        server.greeting = "-NG 401\r\n"
        let connector = FakeConnector(server: server)
        let result = await Self.collect(Self.engine(connector).scan(Self.device, settings: ScanSettings()))
        #expect(result.error == .busy)
        #expect(await connector.attempts == 3)
    }

    @Test("nessun nuovo tentativo per un errore di protocollo")
    func nessunTentativoPerProtocollo() async {
        let connector = FakeConnector(failures: [.protocolViolation("x")])
        let result = await Self.collect(Self.engine(connector).scan(Self.device, settings: ScanSettings()))
        #expect(result.error == .protocolViolation("x"))
        #expect(await connector.attempts == 1)
    }

    @Test("annullare la scansione interrompe l'attesa e chiude la connessione", .timeLimit(.minutes(1)))
    func annullamento() async {
        let silent = SilentByteStream()
        let connector = FakeConnector(makeStream: { silent })
        let engine = Self.engine(connector)
        let task = Task { await Self.collect(engine.scan(Self.device, settings: ScanSettings())) }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        // Il flusso di eventi si chiude senza errore per chi lo consuma; il motore chiude la connessione.
        _ = await task.value
        var closed = false
        for _ in 0..<200 where !closed {
            closed = await silent.closed
            if !closed { try? await Task.sleep(for: .milliseconds(10)) }
        }
        #expect(closed)
    }

    @Test("il client annullato durante la lettura lancia cancelled", .timeLimit(.minutes(1)))
    func annullamentoClient() async {
        let client = BrotherClient(stream: SilentByteStream())
        let task = Task { () -> ScanError? in
            do throws(ScanError) {
                try await client.handshake()
                _ = try await client.query(resolution: 300)
                return nil
            } catch {
                return error
            }
        }
        try? await Task.sleep(for: .milliseconds(100))
        task.cancel()
        #expect(await task.value == .cancelled)
    }

    @Test("la sessione diagnostica registra lo scambio")
    func diagnostica() async throws {
        let session = DiagnosticSession()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("brother-\(UUID().uuidString).txt")
        let log = await session.start(fileURL: url)
        defer { try? FileManager.default.removeItem(at: url) }
        _ = await Self.collect(Self.engine(FakeConnector(), diagnostics: session).scan(Self.device, settings: ScanSettings()))
        let text = await log.text
        #expect(text.contains("Brother: connessione a BRN30055C4D3DCF.local.:54921"))
        #expect(text.contains("scansione X"))
        #expect(text.contains("fine lavoro, 1 pagine"))
    }
}
