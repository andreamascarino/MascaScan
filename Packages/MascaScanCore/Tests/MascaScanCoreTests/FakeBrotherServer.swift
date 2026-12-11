import Foundation
@testable import MascaScanCore

/// Server Brother finto in memoria: risponde al saluto, all'interrogazione `I` e alla scansione `X`
/// come una MFC-9340CDW/9140CDN, secondo lo scenario configurato.
struct FakeBrotherServer: Sendable {
    struct Page: Sendable {
        var jpeg: Data
        var lines: Int
    }

    var greeting = "+OK 200\r\n"
    /// Testo della geometria restituita, oppure `nil` per rispondere con `queryStatus`.
    var geometry: String? = "300,300,2,209,2480,291,3437,"
    var queryStatus: UInt8 = 0xC2
    var pages: [Page] = [Page(jpeg: FakeBrotherServer.fakeJPEG(size: 1000, seed: 1), lines: 3437)]
    /// Byte di dati per record.
    var chunkSize = 300
    /// Se impostato, dopo `statusAfterPages` pagine arriva questo byte di stato al posto del resto.
    var statusDuringScan: UInt8? = nil
    var statusAfterPages = 0
    /// Se vero, la connessione si chiude a metà della prima pagina.
    var dropMidScan = false

    static let flatbed300 = "300,300,2,209,2480,291,3437,"
    static let feeder150 = "150,150,1,209,1240,0,0,"

    /// JPEG finto: marcatori di inizio e fine attorno a byte prevedibili.
    static func fakeJPEG(size: Int, seed: UInt8) -> Data {
        var data = Data([0xFF, 0xD8, 0xFF, 0xE0])
        data.append(contentsOf: (0..<max(0, size - 6)).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ Int(seed)) & 0x7F })
        data.append(contentsOf: [0xFF, 0xD9])
        return data
    }

    func makeStream() -> ScriptedByteStream {
        let server = self
        return ScriptedByteStream(greeting: Data(greeting.utf8)) { request in
            server.respond(to: request)
        }
    }

    func respond(to request: Data) -> Data {
        let bytes = [UInt8](request)
        guard bytes.count >= 2, bytes[0] == 0x1B else { return Data() }
        switch bytes[1] {
        case UInt8(ascii: "I"):
            guard let geometry else { return Data([queryStatus]) }
            var body = Data(geometry.utf8)
            body.append(0x00)
            var reply = Data([0x00, UInt8(body.count & 0xFF), UInt8(body.count >> 8)])
            reply.append(body)
            return reply
        case UInt8(ascii: "X"):
            return scanReply()
        default:
            return Data()
        }
    }

    private func scanReply() -> Data {
        var out = Data()
        for (index, page) in pages.enumerated() {
            if let statusDuringScan, index == statusAfterPages {
                out.append(statusDuringScan)
                return out
            }
            var offset = 0
            var chunkIndex = 0
            let chunkCount = max(1, (page.jpeg.count + chunkSize - 1) / chunkSize)
            while offset < page.jpeg.count {
                let end = min(offset + chunkSize, page.jpeg.count)
                chunkIndex += 1
                let lines = page.lines * chunkIndex / chunkCount
                out.append(BrotherProtocol.encodeDataRecord(page: index + 1, lines: lines, payload: page.jpeg.subdata(in: offset..<end)))
                offset = end
                if dropMidScan { return out }
            }
            out.append(0x82)
            out.append(Data(repeating: 0, count: BrotherProtocol.endOfPageTrailerLength))
        }
        if let statusDuringScan, statusAfterPages >= pages.count {
            out.append(statusDuringScan)
            return out
        }
        out.append(0x80)
        return out
    }
}

/// Connettore finto: fallisce i primi tentativi con gli errori indicati, poi apre un flusso sul server finto.
actor FakeConnector: ByteStreamConnector {
    private var failures: [ScanError]
    private let server: FakeBrotherServer
    private let makeStream: (@Sendable () -> any ByteStream)?
    private(set) var attempts = 0
    private(set) var streams: [ScriptedByteStream] = []

    init(server: FakeBrotherServer = FakeBrotherServer(), failures: [ScanError] = [], makeStream: (@Sendable () -> any ByteStream)? = nil) {
        self.server = server
        self.failures = failures
        self.makeStream = makeStream
    }

    func connect(host: String, port: Int, timeout: Duration) async throws(ScanError) -> any ByteStream {
        attempts += 1
        if !failures.isEmpty { throw failures.removeFirst() }
        if let makeStream { return makeStream() }
        let stream = server.makeStream()
        streams.append(stream)
        return stream
    }
}

/// Flusso che saluta e poi non risponde più (fino all'annullamento), per provare la cancellazione.
actor SilentByteStream: ByteStream {
    private var greeting = Data("+OK 200\r\n".utf8)
    private(set) var closed = false

    func send(_ data: Data) async throws(ScanError) {}
    func receive(maxLength: Int) async throws(ScanError) -> Data {
        if !greeting.isEmpty {
            defer { greeting = Data() }
            return greeting
        }
        do { try await Task.sleep(for: .seconds(30)) } catch { throw .cancelled }
        return Data()
    }
    func close() async { closed = true }
}

/// Scoperta finta: emette gli eventi dati e chiude il flusso.
struct FakeBrotherBrowser: BrotherServiceBrowser {
    var scripted: [DiscoveryEvent]
    func events() -> AsyncStream<DiscoveryEvent> {
        AsyncStream { continuation in
            scripted.forEach { continuation.yield($0) }
            continuation.finish()
        }
    }
}
