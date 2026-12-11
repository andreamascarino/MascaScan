import Foundation

/// Richiesta HTTP verso uno scanner. Indipendente da URLSession: il trasporto vero parla HTTP/1.1
/// sopra un `ByteStream`, quello dei test è un server finto in memoria.
public struct HTTPRequest: Sendable, Hashable {
    public var method: String
    public var host: String
    public var port: Int
    public var useTLS: Bool
    /// Percorso assoluto, con eventuale query (per esempio `/eSCL/ScannerCapabilities`).
    public var path: String
    /// Intestazioni aggiuntive. `Host`, `Content-Length` e `Connection` le mette il trasporto.
    public var headers: [String: String]
    public var body: Data
    /// Tempo massimo per l'intera risposta (connessione, intestazioni e corpo).
    public var timeout: Duration

    public init(
        method: String = "GET",
        host: String,
        port: Int,
        useTLS: Bool = false,
        path: String,
        headers: [String: String] = [:],
        body: Data = Data(),
        timeout: Duration = .seconds(30)
    ) {
        self.method = method
        self.host = host
        self.port = port
        self.useTLS = useTLS
        self.path = path
        self.headers = headers
        self.body = body
        self.timeout = timeout
    }
}

/// Risposta HTTP completa, con il corpo già ricomposto (Content-Length, chunked o fino a chiusura).
public struct HTTPResponse: Sendable, Hashable {
    public var status: Int
    /// Nomi delle intestazioni in minuscolo.
    public var headers: [String: String]
    public var body: Data

    public init(status: Int, headers: [String: String] = [:], body: Data = Data()) {
        self.status = status
        var lowered: [String: String] = [:]
        for (name, value) in headers { lowered[name.lowercased()] = value }
        self.headers = lowered
        self.body = body
    }

    /// Valore di un'intestazione, senza distinzione tra maiuscole e minuscole.
    public func header(_ name: String) -> String? { headers[name.lowercased()] }
}

/// Trasporto HTTP. Gli errori di rete sono `ScanError` (`.unreachable`, `.timeout`, `.protocolViolation`);
/// uno stato HTTP diverso da 2xx NON è un errore del trasporto: lo interpreta chi chiama.
public protocol HTTPTransport: Sendable {
    /// Esegue una richiesta su una connessione nuova. Se `log` è presente registra lo scambio.
    func perform(_ request: HTTPRequest, log: DiagnosticLog?) async throws(ScanError) -> HTTPResponse
}
