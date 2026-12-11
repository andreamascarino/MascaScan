import Foundation

/// Client HTTP/1.1 minimale sopra `ByteStream`. Una connessione nuova per richiesta (`Connection: close`).
/// Niente URLSession: App Transport Security bloccherebbe l'HTTP in chiaro degli scanner, e qui lo scambio
/// grezzo finisce nel registro diagnostico. Il parsing è volutamente tollerante: gli scanner (HP compresi)
/// non sempre rispettano alla lettera le specifiche.
public struct HTTPClient: HTTPTransport {
    private let connector: any SecureByteStreamConnector
    private let connectTimeout: Duration
    private let userAgent: String

    /// Limite massimo del corpo di una risposta.
    static let maxBodyLength = 512 * 1024 * 1024
    /// Limite del blocco delle intestazioni (riga di stato compresa).
    static let maxHeaderBlockLength = 64 * 1024

    public init(
        connector: any SecureByteStreamConnector,
        connectTimeout: Duration = .seconds(5),
        userAgent: String = "MascaScan"
    ) {
        self.connector = connector
        self.connectTimeout = connectTimeout
        self.userAgent = userAgent
    }

    public func perform(_ request: HTTPRequest, log: DiagnosticLog?) async throws(ScanError) -> HTTPResponse {
        let box = StreamBox()
        let result: Result<HTTPResponse, ScanError> = await withTaskCancellationHandler {
            await withTaskGroup(of: Result<HTTPResponse, ScanError>.self) { group in
                group.addTask {
                    do throws(ScanError) {
                        return .success(try await self.exchange(request, log: log, box: box))
                    } catch {
                        return .failure(error)
                    }
                }
                let timeout = request.timeout
                group.addTask {
                    do {
                        try await Task.sleep(for: timeout)
                    } catch {
                        return .failure(.cancelled)
                    }
                    return .failure(.timeout)
                }
                let first = await group.next() ?? .failure(.cancelled)
                // Chiudere il flusso sblocca una lettura rimasta in attesa, così il gruppo può terminare.
                await box.close()
                group.cancelAll()
                return first
            }
        } onCancel: {
            box.closeInBackground()
        }
        await box.close()
        if case .failure = result, Task.isCancelled { throw .cancelled }
        return try result.get()
    }

    // MARK: - Scambio

    private func exchange(_ request: HTTPRequest, log: DiagnosticLog?, box: StreamBox) async throws(ScanError) -> HTTPResponse {
        let hostHeader = Self.hostHeader(for: request)
        let scheme = request.useTLS ? "https" : "http"
        await log?.note("HTTP >> \(request.method) \(scheme)://\(Self.bracketed(request.host)):\(request.port)\(request.path)")

        let stream = try await connector.connect(
            host: request.host, port: request.port, useTLS: request.useTLS, timeout: connectTimeout
        )
        guard await box.adopt(stream) else { throw .cancelled }
        if Task.isCancelled { throw .cancelled }

        let reader = ByteReader(stream: stream, log: log)
        try await reader.write(buildRequest(request, hostHeader: hostHeader), label: "HTTP richiesta")

        let method = request.method.uppercased()
        let response = try await readResponse(reader: reader, isHead: method == "HEAD")
        let type = response.header("content-type") ?? "nessun tipo"
        await log?.note("HTTP << \(response.status) (\(response.body.count) byte, \(type))")
        return response
    }

    // MARK: - Richiesta

    static func bracketed(_ host: String) -> String {
        host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }

    static func hostHeader(for request: HTTPRequest) -> String {
        let host = bracketed(request.host)
        let standard = request.useTLS ? 443 : 80
        return request.port == standard ? host : "\(host):\(request.port)"
    }

    func buildRequest(_ request: HTTPRequest, hostHeader: String) -> Data {
        let method = request.method.uppercased()
        let reserved: Set<String> = ["host", "content-length", "connection"]
        let custom = request.headers
            .filter { !reserved.contains($0.key.lowercased()) }
            .sorted { $0.key.lowercased() < $1.key.lowercased() }
        let customNames = Set(custom.map { $0.key.lowercased() })

        var lines = ["\(method) \(request.path) HTTP/1.1", "Host: \(hostHeader)"]
        if !customNames.contains("user-agent") { lines.append("User-Agent: \(userAgent)") }
        if !customNames.contains("accept") { lines.append("Accept: */*") }
        lines.append("Connection: close")
        if !request.body.isEmpty || method == "POST" || method == "PUT" {
            lines.append("Content-Length: \(request.body.count)")
        }
        for (name, value) in custom { lines.append("\(name): \(value)") }

        var data = Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
        data.append(request.body)
        return data
    }

    // MARK: - Risposta

    private func readResponse(reader: ByteReader, isHead: Bool) async throws(ScanError) -> HTTPResponse {
        while true {
            let (status, headers) = try await readHead(reader: reader)
            // Risposte provvisorie (100 Continue ecc.): si legge quella definitiva. 101 è definitiva.
            if (100..<200).contains(status), status != 101 { continue }
            let hasNoBody = isHead || (100..<200).contains(status) || status == 204 || status == 304
            let body = hasNoBody ? Data() : try await readBody(reader: reader, headers: headers)
            return HTTPResponse(status: status, headers: headers, body: body)
        }
    }

    /// Riga di stato e intestazioni. Chiavi in minuscolo, valori ripuliti, duplicati uniti con `, `.
    private func readHead(reader: ByteReader) async throws(ScanError) -> (Int, [String: String]) {
        var total = 0
        var statusLine = ""
        // Righe vuote prima della riga di stato: tollerate.
        while statusLine.isEmpty {
            let raw = try await reader.readLine(maxLength: Self.maxHeaderBlockLength)
            total += raw.count + 2
            statusLine = String(decoding: raw, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        }
        let status = try Self.parseStatusLine(statusLine)

        var headers: [String: String] = [:]
        var lastName: String?
        while true {
            let raw = try await reader.readLine(maxLength: Self.maxHeaderBlockLength)
            total += raw.count + 2
            guard total <= Self.maxHeaderBlockLength else {
                throw .protocolViolation("intestazioni più lunghe di \(Self.maxHeaderBlockLength) byte")
            }
            if raw.isEmpty { break }
            let line = String(decoding: raw, as: UTF8.self)
            // Riga continuata (obs-fold): si accoda al valore precedente.
            if let first = line.first, first == " " || first == "\t" {
                if let name = lastName {
                    let extra = line.trimmingCharacters(in: .whitespaces)
                    headers[name] = (headers[name] ?? "") + " " + extra
                }
                continue
            }
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty else { continue }
            if let existing = headers[name] {
                headers[name] = existing + ", " + value
            } else {
                headers[name] = value
            }
            lastName = name
        }
        return (status, headers)
    }

    static func parseStatusLine(_ line: String) throws(ScanError) -> Int {
        let parts = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count >= 2,
              parts[0].uppercased().hasPrefix("HTTP/"),
              parts[1].count == 3,
              let status = Int(parts[1]), (100...599).contains(status)
        else {
            throw .protocolViolation("riga di stato non HTTP: \(line.prefix(80))")
        }
        return status
    }

    private func readBody(reader: ByteReader, headers: [String: String]) async throws(ScanError) -> Data {
        let transferEncoding = headers["transfer-encoding"]?.lowercased() ?? ""
        if transferEncoding.split(separator: ",").last?.trimmingCharacters(in: .whitespaces) == "chunked" {
            return try await readChunked(reader: reader)
        }
        if let declared = headers["content-length"] {
            let values = Set(declared.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
            guard values.count == 1, let text = values.first, let length = Int(text), length >= 0 else {
                throw .protocolViolation("Content-Length non valido: \(declared)")
            }
            guard length <= Self.maxBodyLength else {
                throw .protocolViolation("corpo dichiarato di \(length) byte, oltre il limite")
            }
            do {
                return try await reader.read(exactly: length)
            } catch {
                guard case .unreachable = error else { throw error }
                throw .unreachable("corpo troncato: la connessione si è chiusa prima dei \(length) byte dichiarati")
            }
        }
        return try await reader.readToEnd(maxLength: Self.maxBodyLength)
    }

    private func readChunked(reader: ByteReader) async throws(ScanError) -> Data {
        var body = Data()
        while true {
            let sizeLine: Data
            do {
                sizeLine = try await reader.readLine(maxLength: 1024)
            } catch {
                guard case .unreachable = error else { throw error }
                throw .unreachable("corpo troncato: connessione chiusa nel mezzo di una risposta a pezzi")
            }
            // Estensioni dopo `;` ignorate.
            let text = String(decoding: sizeLine, as: UTF8.self)
            let hex = (text.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
                .trimmingCharacters(in: .whitespaces)
            guard let size = Int(hex, radix: 16), size >= 0 else {
                throw .protocolViolation("dimensione del pezzo non valida: \(text.prefix(40))")
            }
            if size == 0 {
                // Trailer fino alla riga vuota; una chiusura qui non perde dati e si tollera.
                while true {
                    do {
                        let trailer = try await reader.readLine(maxLength: Self.maxHeaderBlockLength)
                        if trailer.isEmpty { break }
                    } catch {
                        break
                    }
                }
                return body
            }
            guard size <= Self.maxBodyLength - body.count else {
                throw .protocolViolation("corpo più grande di \(Self.maxBodyLength) byte")
            }
            do {
                body.append(try await reader.read(exactly: size))
                // CRLF che chiude il pezzo.
                _ = try await reader.readLine(maxLength: 1024)
            } catch {
                guard case .unreachable = error else { throw error }
                throw .unreachable("corpo troncato: pezzo incompleto")
            }
        }
    }
}

/// Custodisce il flusso aperto così che timeout e annullamento possano chiuderlo da fuori.
private final class StreamBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stream: (any ByteStream)?
    private var closed = false

    /// Registra il flusso. Se nel frattempo è stato chiuso lo chiude subito e restituisce `false`.
    func adopt(_ newStream: any ByteStream) async -> Bool {
        let accepted = lock.withLock {
            if closed { return false }
            stream = newStream
            return true
        }
        if !accepted { await newStream.close() }
        return accepted
    }

    func close() async {
        let toClose = takeStream()
        await toClose?.close()
    }

    /// Per l'handler di annullamento, che non può attendere.
    func closeInBackground() {
        let toClose = takeStream()
        if let toClose { Task { await toClose.close() } }
    }

    private func takeStream() -> (any ByteStream)? {
        lock.withLock {
            closed = true
            let current = stream
            stream = nil
            return current
        }
    }
}
