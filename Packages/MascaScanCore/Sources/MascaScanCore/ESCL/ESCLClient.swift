import Foundation

/// Dove si sta parlando con lo scanner eSCL: aggiornato dopo un reindirizzamento (per esempio da HTTP
/// a HTTPS) o dopo il ripiego sul percorso `/eSCL`.
public struct ESCLEndpointState: Sendable, Hashable {
    public var host: String
    public var port: Int
    public var useTLS: Bool
    /// Percorso base normalizzato, con la barra iniziale e senza quella finale (per esempio `/eSCL`).
    public var basePath: String

    public init(host: String, port: Int, useTLS: Bool, basePath: String) {
        self.host = host
        self.port = port
        self.useTLS = useTLS
        self.basePath = basePath
    }

    /// Stato iniziale dall'endpoint di rete del dispositivo. Un endpoint locale → `.unsupportedSetting`.
    public init(endpoint: ScannerEndpoint) throws(ScanError) {
        guard case let .network(host, port, useTLS, resourcePath) = endpoint else {
            throw .unsupportedSetting("il motore AirScan lavora solo con scanner di rete")
        }
        self.init(
            host: host,
            port: port > 0 ? port : (useTLS ? 443 : 80),
            useTLS: useTLS,
            basePath: ESCLPath.normalizeBase(resourcePath)
        )
    }

    var urlDescription: String { "\(useTLS ? "https" : "http")://\(host):\(port)\(basePath)" }
}

/// Funzioni sui percorsi eSCL.
public enum ESCLPath {
    public static let defaultBase = "/eSCL"

    /// Percorso base dal campo TXT `rs`: senza barre doppie, con la barra iniziale e senza quella finale.
    /// Assente o vuoto → `/eSCL`.
    public static func normalizeBase(_ raw: String?) -> String {
        let components = (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "/", omittingEmptySubsequences: true)
        guard !components.isEmpty else { return defaultBase }
        return "/" + components.joined(separator: "/")
    }

    /// Unisce pezzi di percorso senza barre doppie. Il risultato inizia sempre con `/`.
    public static func join(_ parts: String...) -> String {
        let components = parts.flatMap { $0.split(separator: "/", omittingEmptySubsequences: true) }
        return "/" + components.joined(separator: "/")
    }

    /// Parti di un valore `Location`.
    struct Location: Equatable {
        var scheme: String?
        var host: String?
        var port: Int?
        /// Percorso così come scritto (può essere relativo), con l'eventuale query.
        var path: String
    }

    /// Scompone un `Location` assoluto (`http://h:p/x`), senza schema (`//h/x`), assoluto nel percorso
    /// (`/x`) o relativo (`x`). Il frammento viene scartato.
    static func parseLocation(_ raw: String) -> Location {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let hash = text.firstIndex(of: "#") { text = String(text[..<hash]) }
        var scheme: String?
        var rest = text
        if let range = text.range(of: "://") {
            scheme = String(text[..<range.lowerBound]).lowercased()
            rest = String(text[range.upperBound...])
        } else if text.hasPrefix("//") {
            rest = String(text.dropFirst(2))
        } else {
            return Location(scheme: nil, host: nil, port: nil, path: text)
        }
        let authorityEnd = rest.firstIndex { $0 == "/" || $0 == "?" } ?? rest.endIndex
        var authority = String(rest[..<authorityEnd])
        var path = String(rest[authorityEnd...])
        if path.hasPrefix("?") { path = "/" + path }
        if path.isEmpty { path = "/" }
        if let at = authority.lastIndex(of: "@") { authority = String(authority[authority.index(after: at)...]) }
        var host = authority
        var port: Int?
        if authority.hasPrefix("[") {
            // IPv6 tra parentesi quadre.
            if let close = authority.firstIndex(of: "]") {
                host = String(authority[authority.index(after: authority.startIndex)..<close])
                let after = authority[authority.index(after: close)...]
                if after.hasPrefix(":") { port = Int(after.dropFirst()) }
            }
        } else if let colon = authority.lastIndex(of: ":") {
            host = String(authority[..<colon])
            port = Int(authority[authority.index(after: colon)...])
        }
        return Location(scheme: scheme, host: host.isEmpty ? nil : host, port: port, path: path)
    }

    /// Risolve un percorso relativo rispetto al percorso della richiesta (RFC 3986, senza query).
    static func resolve(_ relative: String, against requestPath: String) -> String {
        if relative.hasPrefix("/") { return removeDotSegments(relative) }
        var directory = requestPath
        if let query = directory.firstIndex(of: "?") { directory = String(directory[..<query]) }
        if let slash = directory.lastIndex(of: "/") {
            directory = String(directory[...slash])
        } else {
            directory = "/"
        }
        return removeDotSegments(directory + relative)
    }

    private static func removeDotSegments(_ path: String) -> String {
        var query = ""
        var pathOnly = path
        if let mark = path.firstIndex(of: "?") {
            query = String(path[mark...])
            pathOnly = String(path[..<mark])
        }
        var output: [Substring] = []
        for segment in pathOnly.split(separator: "/", omittingEmptySubsequences: true) {
            if segment == "." { continue }
            if segment == ".." { _ = output.popLast(); continue }
            output.append(segment)
        }
        var result = "/" + output.joined(separator: "/")
        if pathOnly.hasSuffix("/"), result != "/" { result += "/" }
        return result + query
    }

    /// Percorso del lavoro dal `Location` di `POST ScanJobs`. Si usa SOLO il percorso: host, porta e
    /// schema del `Location` vengono ignorati, perché molti firmware vi scrivono `localhost`, un IP
    /// interno o lo schema sbagliato. Gestisce anche i `Location` relativi scritti in modi diversi
    /// (`ScanJobs/1`, `1`, `eSCL/ScanJobs/1`). Restituisce `nil` se non resta un percorso utile.
    static func jobPath(fromLocation raw: String, basePath: String) -> String? {
        let location = parseLocation(raw)
        var path = location.path
        if let query = path.firstIndex(of: "?") { path = String(path[..<query]) }
        let trimmed = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard !trimmed.isEmpty else { return nil }
        let resolved: String
        if path.hasPrefix("/") {
            resolved = join(trimmed)
        } else {
            let baseTrimmed = basePath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !baseTrimmed.isEmpty, trimmed.lowercased().hasPrefix(baseTrimmed.lowercased() + "/") {
                resolved = join(trimmed)
            } else if trimmed.lowercased().hasPrefix("scanjobs/") {
                resolved = join(basePath, trimmed)
            } else {
                resolved = join(basePath, "ScanJobs", trimmed)
            }
        }
        // Un percorso che è soltanto la raccolta dei lavori non identifica un lavoro.
        let lower = resolved.lowercased()
        if lower == join(basePath, "ScanJobs").lowercased() || resolved == "/" { return nil }
        return resolved
    }
}

/// Client eSCL/AirScan sopra un trasporto HTTP. Ricorda l'endpoint effettivo dopo reindirizzamenti
/// e ripieghi, così le richieste successive vanno subito nel posto giusto.
public actor ESCLClient {
    /// Esito di `POST ScanJobs`.
    public enum JobCreation: Sendable, Hashable {
        /// Lavoro creato: percorso del lavoro (per esempio `/eSCL/ScanJobs/42`).
        case created(jobPath: String)
        /// 503: lo scanner è occupato. `retryAfter` dall'intestazione `Retry-After`, se c'è.
        case busy(retryAfter: Duration?)
        /// 400 o 409: impostazioni rifiutate.
        case rejected(status: Int)
    }

    /// Esito di `GET <lavoro>/NextDocument`.
    public enum DocumentResult: Sendable, Hashable {
        case page(Data, EncodedImageType)
        /// 503: la pagina non è ancora pronta.
        case notReady(retryAfter: Duration?)
        /// 404 o 410: non ci sono altri documenti.
        case finished(status: Int)
    }

    public private(set) var endpoint: ESCLEndpointState
    private let transport: any HTTPTransport
    private let log: DiagnosticLog?
    private let requestTimeout: Duration
    private let nextDocumentTimeout: Duration
    /// Reindirizzamenti seguiti al massimo per ogni richiesta.
    public static let maxRedirects = 3

    public init(
        endpoint: ESCLEndpointState,
        transport: any HTTPTransport,
        log: DiagnosticLog? = nil,
        requestTimeout: Duration = .seconds(15),
        nextDocumentTimeout: Duration = .seconds(300)
    ) {
        self.endpoint = endpoint
        self.transport = transport
        self.log = log
        self.requestTimeout = requestTimeout
        self.nextDocumentTimeout = nextDocumentTimeout
    }

    // MARK: Operazioni

    /// `GET ScannerCapabilities`. Se il percorso annunciato dà 404 riprova con `/eSCL`.
    public func capabilities() async throws(ScanError) -> ESCLCapabilities {
        var response = try await send("GET", suffix: "ScannerCapabilities")
        if response.status == 404, endpoint.basePath != ESCLPath.defaultBase {
            await log?.note("eSCL: 404 sul percorso \(endpoint.basePath), riprovo con \(ESCLPath.defaultBase)")
            endpoint.basePath = ESCLPath.defaultBase
            response = try await send("GET", suffix: "ScannerCapabilities")
        }
        guard response.status == 200 else {
            throw .protocolViolation("le capacità dello scanner non sono disponibili (HTTP \(response.status))")
        }
        return try ESCLCapabilities(xml: response.body)
    }

    /// `GET ScannerStatus`.
    public func status() async throws(ScanError) -> ESCLStatus {
        let response = try await send("GET", suffix: "ScannerStatus")
        guard response.status == 200 else {
            throw .protocolViolation("lo stato dello scanner non è disponibile (HTTP \(response.status))")
        }
        let status = try ESCLStatus(xml: response.body)
        await log?.note("eSCL: stato \(status.state), alimentatore \(status.adfState.map { "\($0)" } ?? "non indicato"), lavori \(status.jobs.count)")
        return status
    }

    /// `POST ScanJobs` con il documento `ScanSettings`.
    public func createJob(_ settingsXML: Data) async throws(ScanError) -> JobCreation {
        let response = try await send(
            "POST",
            suffix: "ScanJobs",
            headers: ["Content-Type": "text/xml"],
            body: settingsXML
        )
        switch response.status {
        case 200, 201:
            guard let location = response.header("Location"), !location.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw .protocolViolation("lo scanner ha accettato la scansione ma non ha indicato dove scaricarla (manca Location)")
            }
            guard let path = ESCLPath.jobPath(fromLocation: location, basePath: endpoint.basePath) else {
                throw .protocolViolation("lo scanner ha indicato un indirizzo di scansione non valido («\(location)»)")
            }
            await log?.note("eSCL: lavoro creato, Location «\(location)» → \(path)")
            return .created(jobPath: path)
        case 503:
            return .busy(retryAfter: Self.retryAfter(response))
        case 400, 409:
            return .rejected(status: response.status)
        default:
            throw .protocolViolation("lo scanner ha rifiutato la richiesta di scansione (HTTP \(response.status))")
        }
    }

    /// `GET <lavoro>/NextDocument`. Il tipo dell'immagine si riconosce dai byte, non da Content-Type.
    public func nextDocument(jobPath: String) async throws(ScanError) -> DocumentResult {
        let response = try await send("GET", path: ESCLPath.join(jobPath, "NextDocument"), timeout: nextDocumentTimeout)
        switch response.status {
        case 200:
            guard !response.body.isEmpty else {
                throw .protocolViolation("lo scanner ha inviato una pagina vuota")
            }
            let type = try Self.imageType(of: response.body)
            await log?.note("eSCL: ricevuta pagina \(type.rawValue) di \(response.body.count) byte")
            return .page(response.body, type)
        case 503:
            return .notReady(retryAfter: Self.retryAfter(response))
        case 404, 410:
            return .finished(status: response.status)
        default:
            throw .protocolViolation("errore nello scaricare la pagina (HTTP \(response.status))")
        }
    }

    /// `DELETE <lavoro>`: annulla o chiude il lavoro. Restituisce lo stato HTTP.
    @discardableResult
    public func deleteJob(jobPath: String) async throws(ScanError) -> Int {
        try await send("DELETE", path: jobPath).status
    }

    // MARK: Utilità

    /// Riconosce JPEG, PNG e TIFF dai byte iniziali. Un PDF o un formato ignoto → `.protocolViolation`.
    public static func imageType(of data: Data) throws(ScanError) -> EncodedImageType {
        let bytes = [UInt8](data.prefix(8))
        if bytes.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if bytes.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if bytes.starts(with: [0x49, 0x49, 0x2A, 0x00]) || bytes.starts(with: [0x4D, 0x4D, 0x00, 0x2A]) { return .tiff }
        if bytes.starts(with: Array("%PDF".utf8)) {
            throw .protocolViolation("lo scanner ha inviato un PDF invece di un'immagine")
        }
        throw .protocolViolation("lo scanner ha inviato un'immagine in un formato non riconosciuto")
    }

    /// `Retry-After` in secondi (la forma con data non si usa sugli scanner).
    static func retryAfter(_ response: HTTPResponse) -> Duration? {
        guard let raw = response.header("Retry-After")?.trimmingCharacters(in: .whitespaces),
              let seconds = Int(raw), seconds >= 0 else { return nil }
        return .seconds(seconds)
    }

    private func send(
        _ method: String,
        suffix: String,
        headers: [String: String] = [:],
        body: Data = Data()
    ) async throws(ScanError) -> HTTPResponse {
        try await send(method, path: ESCLPath.join(endpoint.basePath, suffix), suffix: suffix, headers: headers, body: body)
    }

    /// Esegue la richiesta seguendo fino a 3 reindirizzamenti (stesso metodo e corpo). 401/403 → `.unreachable`.
    private func send(
        _ method: String,
        path initialPath: String,
        suffix: String? = nil,
        headers: [String: String] = [:],
        body: Data = Data(),
        timeout: Duration? = nil
    ) async throws(ScanError) -> HTTPResponse {
        var path = initialPath
        var redirects = 0
        while true {
            if Task.isCancelled { throw .cancelled }
            let request = HTTPRequest(
                method: method,
                host: endpoint.host,
                port: endpoint.port,
                useTLS: endpoint.useTLS,
                path: path,
                headers: headers,
                body: body,
                timeout: timeout ?? requestTimeout
            )
            await log?.note("eSCL: \(method) \(endpoint.useTLS ? "https" : "http")://\(endpoint.host):\(endpoint.port)\(path)")
            let response = try await transport.perform(request, log: log)
            await log?.note("eSCL: risposta HTTP \(response.status) a \(method) \(path), \(response.body.count) byte")
            switch response.status {
            case 301, 302, 307, 308:
                guard let location = response.header("Location"), !location.trimmingCharacters(in: .whitespaces).isEmpty else {
                    throw .protocolViolation("reindirizzamento senza destinazione (HTTP \(response.status))")
                }
                redirects += 1
                guard redirects <= Self.maxRedirects else {
                    throw .protocolViolation("troppi reindirizzamenti dallo scanner")
                }
                path = applyRedirect(location, from: path, suffix: suffix)
                await log?.note("eSCL: reindirizzato a \(endpoint.useTLS ? "https" : "http")://\(endpoint.host):\(endpoint.port)\(path)")
            case 401, 403:
                throw .unreachable(
                    "lo scanner rifiuta l'accesso (HTTP \(response.status)): la scansione via rete potrebbe essere disattivata "
                        + "o protetta da password nelle impostazioni dello scanner. Aprire la pagina web della stampante, "
                        + "sezione Scansione o Sicurezza, e attivare la scansione da computer (eSCL/AirScan)"
                )
            default:
                return response
            }
        }
    }

    /// Aggiorna l'endpoint secondo il `Location` di un reindirizzamento e restituisce il nuovo percorso.
    /// Host locali (`localhost`, `127.0.0.1`, `::1`) nel `Location` vengono ignorati: si resta sull'host attuale.
    private func applyRedirect(_ raw: String, from currentPath: String, suffix: String?) -> String {
        let location = ESCLPath.parseLocation(raw)
        var state = endpoint
        if let scheme = location.scheme {
            state.useTLS = scheme == "https"
            state.port = location.port ?? (state.useTLS ? 443 : 80)
        } else if let port = location.port {
            state.port = port
        }
        if let host = location.host, !Self.isLoopback(host) {
            state.host = host
        }
        let newPath = ESCLPath.resolve(location.path, against: currentPath)
        // Se il nuovo percorso finisce con la stessa risorsa, se ne ricava il nuovo percorso base.
        if let suffix {
            let tail = ESCLPath.join(suffix)
            let bare = newPath.split(separator: "?", maxSplits: 1).first.map(String.init) ?? newPath
            if bare.lowercased().hasSuffix(tail.lowercased()) {
                let base = String(bare.dropLast(tail.count))
                // Base vuota = risorse alla radice del server.
                let isRoot = base.split(separator: "/").isEmpty
                state.basePath = isRoot ? "" : ESCLPath.normalizeBase(base)
            }
        }
        endpoint = state
        return newPath
    }

    private static func isLoopback(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "localhost" || lower.hasPrefix("127.") || lower == "::1" || lower == "0.0.0.0"
    }
}
