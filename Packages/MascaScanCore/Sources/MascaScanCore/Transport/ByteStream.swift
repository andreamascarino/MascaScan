import Foundation

/// Connessione a flusso di byte (TCP o finta in memoria). I client di protocollo dipendono solo da questa
/// astrazione, così i test usano un server finto senza rete.
public protocol ByteStream: Sendable {
    /// Invia tutti i byte.
    func send(_ data: Data) async throws(ScanError)
    /// Riceve fino a `maxLength` byte. Restituisce `Data()` vuoto quando il peer ha chiuso.
    func receive(maxLength: Int) async throws(ScanError) -> Data
    /// Chiude la connessione. Chiamarla più volte non è un errore.
    func close() async
}

/// Apre connessioni verso un host. L'implementazione reale (Network.framework) vive dietro `#if canImport(Network)`.
public protocol ByteStreamConnector: Sendable {
    func connect(host: String, port: Int, timeout: Duration) async throws(ScanError) -> any ByteStream
}

/// Connettore che sa anche aprire connessioni cifrate (TLS), per gli scanner con eSCL su HTTPS.
public protocol SecureByteStreamConnector: ByteStreamConnector {
    func connect(host: String, port: Int, useTLS: Bool, timeout: Duration) async throws(ScanError) -> any ByteStream
}

extension SecureByteStreamConnector {
    /// Senza indicazioni la connessione è in chiaro.
    public func connect(host: String, port: Int, timeout: Duration) async throws(ScanError) -> any ByteStream {
        try await connect(host: host, port: port, useTLS: false, timeout: timeout)
    }
}

/// Lettore bufferizzato sopra un `ByteStream`: letture esatte e per riga, con limiti di dimensione.
public actor ByteReader {
    public let stream: any ByteStream
    private var buffer = Data()
    private let log: DiagnosticLog?

    public init(stream: any ByteStream, log: DiagnosticLog? = nil) {
        self.stream = stream
        self.log = log
    }

    /// Legge esattamente `count` byte o lancia `.unreachable` se la connessione si chiude prima.
    public func read(exactly count: Int) async throws(ScanError) -> Data {
        while buffer.count < count { try await fill() }
        let out = Data(buffer.prefix(count))
        buffer.removeFirst(count)
        return out
    }

    /// Legge una riga terminata da `\n` e la restituisce senza `\r\n`.
    public func readLine(maxLength: Int = 256) async throws(ScanError) -> Data {
        while true {
            if let index = buffer.firstIndex(of: 0x0A) {
                let line = Data(buffer[buffer.startIndex..<index].filter { $0 != 0x0D })
                buffer.removeSubrange(buffer.startIndex...index)
                return line
            }
            guard buffer.count < maxLength else { throw .protocolViolation("riga più lunga di \(maxLength) byte") }
            try await fill()
        }
    }

    /// Legge fino alla chiusura della connessione da parte del peer. Se i byte superano `maxLength`
    /// lancia `.protocolViolation`.
    public func readToEnd(maxLength: Int) async throws(ScanError) -> Data {
        var out = buffer
        buffer = Data()
        while true {
            guard out.count <= maxLength else { throw .protocolViolation("corpo più grande di \(maxLength) byte") }
            let chunk = try await stream.receive(maxLength: 65536)
            if chunk.isEmpty { return out }
            await log?.record(.received, chunk)
            out.append(chunk)
        }
    }

    public func write(_ data: Data, label: String = "") async throws(ScanError) {
        await log?.record(.sent, data, label: label)
        try await stream.send(data)
    }

    private func fill() async throws(ScanError) {
        let chunk = try await stream.receive(maxLength: 65536)
        guard !chunk.isEmpty else { throw .unreachable("connessione chiusa dallo scanner") }
        await log?.record(.received, chunk)
        buffer.append(chunk)
    }
}

/// Flusso finto in memoria per i test: il "server" è una funzione che riceve ciò che il client invia
/// e restituisce i byte da rispondere. Il saluto iniziale arriva subito.
public actor ScriptedByteStream: ByteStream {
    public typealias Responder = @Sendable (Data) -> Data

    private var pending: Data
    private var closed = false
    private let responder: Responder
    public private(set) var sentData: [Data] = []

    public init(greeting: Data = Data(), responder: @escaping Responder) {
        self.pending = greeting
        self.responder = responder
    }

    public func send(_ data: Data) async throws(ScanError) {
        guard !closed else { throw .unreachable("flusso chiuso") }
        sentData.append(data)
        pending.append(responder(data))
    }

    public func receive(maxLength: Int) async throws(ScanError) -> Data {
        guard !closed, !pending.isEmpty else { return Data() }
        let out = Data(pending.prefix(maxLength))
        pending.removeFirst(out.count)
        return out
    }

    public func close() async { closed = true }
}
