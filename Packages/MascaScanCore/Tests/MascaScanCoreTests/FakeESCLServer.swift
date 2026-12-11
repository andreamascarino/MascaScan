import Foundation
@testable import MascaScanCore

/// Server eSCL finto in memoria: implementa `HTTPTransport` a livello di richiesta e risposta,
/// registra tutte le richieste e riproduce i comportamenti (e le stranezze) dei firmware veri.
actor FakeESCLServer: HTTPTransport {
    /// Come scrivere `Location` nella risposta a `POST ScanJobs`.
    enum LocationStyle: Sendable {
        /// `ScanJobs/<id>` (relativo).
        case relative
        /// Solo l'identificativo (`<id>`), relativo alla raccolta.
        case bareID
        /// `/eSCL/ScanJobs/<id>`.
        case absolutePath
        /// `http://altro-host:8080/eSCL/ScanJobs/<id>`.
        case absoluteOtherHost
        /// `https://<host>/eSCL/ScanJobs/<id>` mentre si parla in HTTP.
        case absoluteHTTPS
        /// `http://localhost/eSCL/ScanJobs/<id>` (stranezza HP).
        case localhost
        /// Nessun `Location`.
        case missing
    }

    /// Passo a cui iniettare un errore di trasporto.
    enum Step: Sendable, Hashable {
        case capabilities
        case status
        case createJob
        /// n-esima richiesta NextDocument (da 1).
        case nextDocument(Int)
        case delete
    }

    struct Config: Sendable {
        var capabilitiesXML: String = ESCLFixtures.hpEnvyPlatenOnly
        /// Percorso base servito dal server (le altre richieste ricevono 404).
        var resourcePath: String = "/eSCL"
        /// Stati restituiti in sequenza; l'ultimo si ripete. Vuoto → 404 su ScannerStatus.
        var statuses: [String] = [ESCLFixtures.idle]
        /// Risposte 503 prima di accettare la creazione del lavoro.
        var createBusyCount: Int = 0
        /// Valore di `Retry-After` nelle risposte 503 alla creazione.
        var createRetryAfter: String?
        /// Stato con cui rifiutare le prime `rejectCount` richieste di creazione (400 o 409).
        var rejectStatus: Int = 409
        var rejectCount: Int = 0
        /// Stato diverso da tutti gli altri da dare alla creazione (per esempio 500).
        var createStatusOverride: Int?
        var locationStyle: LocationStyle = .absolutePath
        /// Pagine da restituire.
        var pages: [Data] = [ESCLFixtures.jpeg(1)]
        /// Risposte 503 prima della pagina di indice i (da 0).
        var notReadyBeforePage: [Int: Int] = [:]
        /// Stato con cui finiscono i documenti: 404 oppure 410.
        var endStatus: Int = 404
        /// Risponde 301 a ogni richiesta in chiaro verso HTTPS sulla 443.
        var redirectToHTTPS: Bool = false
        /// Risponde 401 a tutto.
        var unauthorized: Bool = false
        /// Errore di trasporto al passo indicato.
        var failure: (step: Step, error: ScanError)?
        /// Stato HTTP diverso da dare a NextDocument (per esempio 500), dopo `pages`.
        var nextDocumentStatusOverride: Int?
        /// NextDocument resta in attesa finché il task non viene annullato.
        var hangOnNextDocument: Bool = false
    }

    private(set) var config: Config
    private(set) var requests: [HTTPRequest] = []
    private(set) var jobPaths: [String] = []
    /// Vero se il piano ha ricevuto un secondo NextDocument dopo la pagina: su uno scanner vero
    /// avvierebbe una seconda scansione indesiderata.
    private(set) var unwantedSecondScan = false
    private var statusIndex = 0
    private var createCount = 0
    private var nextDocumentCount = 0
    private var pagesServed = 0
    private var notReadyServed: [Int: Int] = [:]
    private var jobSource: [String: String] = [:]

    let host: String

    init(host: String = "HP00110A1B2C3D.local.", config: Config = Config()) {
        self.host = host
        self.config = config
    }

    func update(_ change: @Sendable (inout Config) -> Void) {
        change(&config)
    }

    // MARK: Interrogazioni per i test

    func paths(_ method: String? = nil) -> [String] {
        requests.filter { method == nil || $0.method == method }.map(\.path)
    }

    func count(method: String, suffix: String) -> Int {
        requests.filter { $0.method == method && $0.path.hasSuffix(suffix) }.count
    }

    var nextDocumentRequests: Int { count(method: "GET", suffix: "/NextDocument") }
    var deleteRequests: [String] { requests.filter { $0.method == "DELETE" }.map(\.path) }
    var postedBodies: [String] {
        requests.filter { $0.method == "POST" }.map { String(decoding: $0.body, as: UTF8.self) }
    }

    // MARK: HTTPTransport

    func perform(_ request: HTTPRequest, log: DiagnosticLog?) async throws(ScanError) -> HTTPResponse {
        requests.append(request)
        await log?.record(.sent, Data("\(request.method) \(request.path)".utf8), label: "HTTP")

        if config.redirectToHTTPS, !request.useTLS {
            return HTTPResponse(status: 301, headers: ["Location": "https://\(host)\(request.path)"])
        }
        if config.unauthorized {
            return HTTPResponse(status: 401, headers: ["WWW-Authenticate": "Basic realm=\"HP\""])
        }
        let base = config.resourcePath
        guard request.path.hasPrefix(base + "/") else { return HTTPResponse(status: 404) }
        let rest = String(request.path.dropFirst(base.count))

        switch (request.method, rest) {
        case ("GET", "/ScannerCapabilities"):
            try fail(.capabilities)
            return HTTPResponse(status: 200, headers: ["Content-Type": "text/xml"], body: Data(config.capabilitiesXML.utf8))
        case ("GET", "/ScannerStatus"):
            try fail(.status)
            guard !config.statuses.isEmpty else { return HTTPResponse(status: 404) }
            let xml = config.statuses[min(statusIndex, config.statuses.count - 1)]
            statusIndex += 1
            return HTTPResponse(status: 200, headers: ["Content-Type": "text/xml"], body: Data(xml.utf8))
        case ("POST", "/ScanJobs"):
            try fail(.createJob)
            return createJob(request)
        default:
            break
        }

        if request.method == "GET", rest.hasSuffix("/NextDocument") {
            let job = String(request.path.dropLast("/NextDocument".count))
            guard jobPaths.contains(job) else { return HTTPResponse(status: 404) }
            nextDocumentCount += 1
            try fail(.nextDocument(nextDocumentCount))
            if config.hangOnNextDocument {
                // Attende fino all'annullamento, come uno scanner che sta acquisendo.
                do { try await Task.sleep(for: .seconds(60)) } catch { throw .timeout }
                throw .timeout
            }
            return nextDocument(job: job)
        }
        if request.method == "DELETE", jobPaths.contains(request.path) {
            try fail(.delete)
            return HTTPResponse(status: 200)
        }
        return HTTPResponse(status: 404)
    }

    private func fail(_ step: Step) throws(ScanError) {
        if let failure = config.failure, failure.step == step { throw failure.error }
    }

    private func createJob(_ request: HTTPRequest) -> HTTPResponse {
        createCount += 1
        if let status = config.createStatusOverride { return HTTPResponse(status: status) }
        if createCount <= config.createBusyCount {
            var headers: [String: String] = [:]
            if let retry = config.createRetryAfter { headers["Retry-After"] = retry }
            return HTTPResponse(status: 503, headers: headers)
        }
        if createCount - config.createBusyCount <= config.rejectCount {
            return HTTPResponse(status: config.rejectStatus)
        }
        let id = "7f1e2d3c-\(String(format: "%04d", jobPaths.count + 1))-1000-8000-00110a1b2c3d"
        let path = "\(config.resourcePath)/ScanJobs/\(id)"
        jobPaths.append(path)
        let body = String(decoding: request.body, as: UTF8.self)
        jobSource[path] = body.contains(">Feeder<") ? "Feeder" : "Platen"
        let location: String?
        switch config.locationStyle {
        case .relative: location = "ScanJobs/\(id)"
        case .bareID: location = id
        case .absolutePath: location = path
        case .absoluteOtherHost: location = "http://192.168.223.1:8080\(path)"
        case .absoluteHTTPS: location = "https://\(host)\(path)"
        case .localhost: location = "http://localhost\(path)"
        case .missing: location = nil
        }
        var headers: [String: String] = [:]
        if let location { headers["Location"] = location }
        return HTTPResponse(status: 201, headers: headers)
    }

    private func nextDocument(job: String) -> HTTPResponse {
        let index = pagesServed
        let wanted = config.notReadyBeforePage[index] ?? 0
        if notReadyServed[index, default: 0] < wanted, index < config.pages.count {
            notReadyServed[index, default: 0] += 1
            return HTTPResponse(status: 503)
        }
        if jobSource[job] == "Platen", pagesServed >= 1 {
            // Uno scanner vero avvierebbe un'altra scansione del vetro.
            unwantedSecondScan = true
        }
        if index < config.pages.count {
            pagesServed += 1
            return HTTPResponse(status: 200, headers: ["Content-Type": "image/jpeg"], body: config.pages[index])
        }
        if let status = config.nextDocumentStatusOverride { return HTTPResponse(status: status) }
        return HTTPResponse(status: config.endStatus)
    }
}

/// Browser eSCL finto: emette gli eventi indicati e chiude il flusso.
struct FakeESCLBrowser: ESCLServiceBrowser {
    var scripted: [DiscoveryEvent]
    func events() -> AsyncStream<DiscoveryEvent> {
        let events = scripted
        return AsyncStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }
}
