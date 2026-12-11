import Foundation

/// Client del protocollo di rete Brother sopra un `ByteStream` già aperto.
/// Una sessione: `handshake()`, `query(resolution:)`, poi eventualmente `scan(...)`, infine `close()`.
public actor BrotherClient {
    private let stream: any ByteStream
    private let reader: ByteReader
    private let log: DiagnosticLog?

    public init(stream: any ByteStream, log: DiagnosticLog? = nil) {
        self.stream = stream
        self.reader = ByteReader(stream: stream, log: log)
        self.log = log
    }

    /// Legge il saluto (`+OK 200`) e lo restituisce. `-NG…` diventa `.busy`.
    @discardableResult
    public func handshake() async throws(ScanError) -> String {
        let line = String(decoding: try await reader.readLine(), as: UTF8.self)
        await log?.note("Brother: saluto \"\(line)\"")
        try BrotherProtocol.checkGreeting(line)
        return line
    }

    /// Chiede la geometria alla risoluzione data. Dice anche se c'è carta nell'ADF (sorgente 1).
    public func query(resolution: Int) async throws(ScanError) -> BrotherGeometry {
        try await reader.write(BrotherProtocol.queryCommand(resolution: resolution), label: "interrogazione I")
        let first = try await reader.read(exactly: 1)[0]
        guard first == 0x00 else {
            await log?.note(String(format: "Brother: stato 0x%02X invece della geometria", first))
            throw BrotherProtocol.error(forStatus: first)
        }
        let lengthBytes = [UInt8](try await reader.read(exactly: 2))
        let length = Int(lengthBytes[0]) | Int(lengthBytes[1]) << 8
        guard length > 0, length <= 1024 else {
            throw .protocolViolation("lunghezza della geometria fuori misura: \(length)")
        }
        let body = try await reader.read(exactly: length)
        let geometry = try BrotherProtocol.parseGeometry(body)
        await log?.note("Brother: geometria \(String(decoding: body.prefix { $0 != 0 }, as: UTF8.self)) → \(geometry.source == .feeder ? "ADF" : "piano")")
        return geometry
    }

    /// Avvia la scansione e riceve tutte le pagine. `onPage` è chiamata appena una pagina è completa;
    /// `onProgress` riceve pagina (da 0) e righe consegnate finora.
    /// La cancellazione del task interrompe la lettura con `.cancelled`.
    @discardableResult
    public func scan(
        resolution: Int,
        region: BrotherRegion,
        feeder: Bool,
        onPage: @Sendable (BrotherPageData) -> Void,
        onProgress: (@Sendable (_ page: Int, _ lines: Int) -> Void)? = nil
    ) async throws(ScanError) -> [BrotherPageData] {
        let command = BrotherProtocol.scanCommand(resolution: resolution, region: region, feeder: feeder)
        try await reader.write(command, label: "scansione X")
        await log?.note("Brother: scansione \(resolution) DPI, regione \(region.x),\(region.y) \(region.width)×\(region.height), \(feeder ? "ADF" : "piano")")

        var pages: [BrotherPageData] = []
        var current = Data()
        var lines = 0
        var total = 0

        func finishPage() {
            guard !current.isEmpty else { return }
            let page = BrotherPageData(index: pages.count, jpeg: current, lines: lines)
            pages.append(page)
            onPage(page)
            current = Data()
            lines = 0
        }

        while true {
            if Task.isCancelled { throw .cancelled }
            let record = try await readRecord()
            switch record {
            case let .data(page, recordLines, payload):
                total += payload.count
                guard current.count + payload.count <= BrotherProtocol.maxPageBytes,
                      total <= BrotherProtocol.maxJobBytes else {
                    throw .protocolViolation("dati di scansione oltre il limite di sicurezza")
                }
                current.append(payload)
                lines = recordLines
                onProgress?(page, recordLines)
            case .endOfPage:
                await log?.note("Brother: fine pagina \(pages.count + 1), \(lines) righe, \(current.count) byte")
                finishPage()
            case .endOfJob:
                finishPage()
                await log?.note("Brother: fine lavoro, \(pages.count) pagine")
                return pages
            case let .status(code):
                await log?.note(String(format: "Brother: stato 0x%02X durante la scansione", code))
                throw BrotherProtocol.error(forStatus: code)
            }
        }
    }

    /// Legge un record completo della risposta alla scansione.
    private func readRecord() async throws(ScanError) -> BrotherRecord {
        let type = try await reader.read(exactly: 1)[0]
        switch type {
        case 0x80:
            return .endOfJob
        case 0x82:
            _ = try await reader.read(exactly: BrotherProtocol.endOfPageTrailerLength)
            return .endOfPage
        case 0x81...0xFF:
            return .status(type)
        default:
            var header = Data([type])
            header.append(try await reader.read(exactly: BrotherProtocol.dataHeaderLength - 1))
            let parsed = BrotherProtocol.parseDataHeader(header)
            let payload = parsed.length > 0 ? try await reader.read(exactly: parsed.length) : Data()
            return .data(page: parsed.page, lines: parsed.lines, payload: payload)
        }
    }

    public func close() async {
        await stream.close()
    }
}
