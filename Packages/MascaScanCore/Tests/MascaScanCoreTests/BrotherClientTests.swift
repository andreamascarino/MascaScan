import Foundation
import Testing
@testable import MascaScanCore

/// Raccoglie le pagine passate a `onPage` (chiamata in modo sincrono dal client).
final class PageCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [BrotherPageData] = []
    func add(_ page: BrotherPageData) { lock.lock(); stored.append(page); lock.unlock() }
    var pages: [BrotherPageData] { lock.lock(); defer { lock.unlock() }; return stored }
}

@Suite("Client Brother")
struct BrotherClientTests {
    @Test("saluto, interrogazione e scansione dal piano")
    func scansionePiano() async throws {
        let jpeg = FakeBrotherServer.fakeJPEG(size: 1000, seed: 7)
        var server = FakeBrotherServer()
        server.pages = [.init(jpeg: jpeg, lines: 3437)]
        let stream = server.makeStream()
        let client = BrotherClient(stream: stream)

        #expect(try await client.handshake() == "+OK 200")
        let geometry = try await client.query(resolution: 300)
        #expect(geometry.source == .flatbed)
        let region = BrotherProtocol.region(for: .a4, geometry: geometry)
        let collector = PageCollector()
        let pages = try await client.scan(resolution: 300, region: region, feeder: false) { collector.add($0) }
        await client.close()

        #expect(pages.count == 1)
        #expect(pages[0].jpeg == jpeg)
        #expect(pages[0].lines == 3437)
        #expect(pages[0].index == 0)
        #expect(collector.pages == pages)
        let sent = await stream.sentData
        #expect(sent.count == 2)
        #expect(sent[0] == BrotherProtocol.queryCommand(resolution: 300))
        #expect(sent[1] == BrotherProtocol.scanCommand(resolution: 300, region: region, feeder: false))
    }

    @Test("ADF con due pagine: righe valide dal contatore")
    func scansioneADF() async throws {
        var server = FakeBrotherServer()
        server.geometry = FakeBrotherServer.feeder150
        server.pages = [
            .init(jpeg: FakeBrotherServer.fakeJPEG(size: 900, seed: 1), lines: 1650),
            .init(jpeg: FakeBrotherServer.fakeJPEG(size: 700, seed: 2), lines: 1702),
        ]
        let client = BrotherClient(stream: server.makeStream())
        try await client.handshake()
        let geometry = try await client.query(resolution: 150)
        #expect(geometry.source == .feeder)
        let region = BrotherProtocol.region(for: .a4, geometry: geometry)
        let pages = try await client.scan(resolution: 150, region: region, feeder: true) { _ in }
        #expect(pages.map(\.lines) == [1650, 1702])
        #expect(pages.map(\.index) == [0, 1])
        #expect(pages[1].jpeg == server.pages[1].jpeg)
    }

    @Test("ADF vuoto all'interrogazione")
    func statoInterrogazione() async throws {
        var server = FakeBrotherServer()
        server.geometry = nil
        server.queryStatus = 0xC2
        let client = BrotherClient(stream: server.makeStream())
        try await client.handshake()
        await #expect(throws: ScanError.feederEmpty) { try await client.query(resolution: 300) }
    }

    @Test("inceppamento durante la scansione dopo la prima pagina")
    func statoDuranteScansione() async throws {
        var server = FakeBrotherServer()
        server.geometry = FakeBrotherServer.feeder150
        server.pages = [.init(jpeg: FakeBrotherServer.fakeJPEG(size: 500, seed: 1), lines: 100),
                        .init(jpeg: FakeBrotherServer.fakeJPEG(size: 500, seed: 2), lines: 100)]
        server.statusDuringScan = 0xC3
        server.statusAfterPages = 1
        let client = BrotherClient(stream: server.makeStream())
        try await client.handshake()
        _ = try await client.query(resolution: 150)
        let collector = PageCollector()
        await #expect(throws: ScanError.paperJam) {
            try await client.scan(resolution: 150, region: BrotherRegion(x: 0, y: 0, width: 1232, height: 0), feeder: true) { collector.add($0) }
        }
        #expect(collector.pages.count == 1)
    }

    @Test("scanner occupato: saluto -NG")
    func occupato() async throws {
        var server = FakeBrotherServer()
        server.greeting = "-NG 401\r\n"
        let client = BrotherClient(stream: server.makeStream())
        await #expect(throws: ScanError.busy) { try await client.handshake() }
    }

    @Test("connessione chiusa a metà pagina")
    func connessioneChiusa() async throws {
        var server = FakeBrotherServer()
        server.dropMidScan = true
        let client = BrotherClient(stream: server.makeStream())
        try await client.handshake()
        let geometry = try await client.query(resolution: 300)
        await #expect(throws: ScanError.self) {
            try await client.scan(resolution: 300, region: BrotherProtocol.region(for: .a4, geometry: geometry), feeder: false) { _ in }
        }
    }

    @Test("il registro diagnostico contiene lo scambio")
    func registroDiagnostico() async throws {
        let log = DiagnosticLog()
        let client = BrotherClient(stream: FakeBrotherServer().makeStream(), log: log)
        try await client.handshake()
        _ = try await client.query(resolution: 300)
        let text = await log.text
        #expect(text.contains("+OK 200"))
        #expect(text.contains(">> interrogazione I"))
        #expect(text.contains("<<"))
        #expect(text.contains("geometria 300,300,2,209,2480,291,3437,"))
    }
}
