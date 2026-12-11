import Foundation

/// Tentativi, attese e tempi massimi del motore eSCL. I test usano attese nulle.
public struct ESCLRetryPolicy: Sendable, Hashable {
    /// Letture dello stato in tutto quando lo scanner è `Processing` o `Testing` prima di arrendersi con `.busy`.
    public var busyStateAttempts: Int
    /// Attesa tra due letture dello stato quando lo scanner è occupato.
    public var busyStateDelay: Duration
    /// Tentativi in tutto di `POST ScanJobs` quando lo scanner risponde 503.
    public var createJobAttempts: Int
    /// Attesa crescente prima del nuovo tentativo n (1, 2, …): `createJobDelay * n`.
    public var createJobDelay: Duration
    /// Tetto all'attesa chiesta dallo scanner con `Retry-After`.
    public var maxRetryAfter: Duration
    /// Risposte 503 consecutive accettate su `NextDocument` prima di arrendersi con `.timeout`.
    public var nextDocumentAttempts: Int
    /// Attesa dopo un 503 su `NextDocument`.
    public var nextDocumentDelay: Duration
    /// Pausa tra una pagina e la successiva dall'alimentatore (alcuni firmware rispondono 404 per errore
    /// se la richiesta arriva subito dopo la pagina precedente).
    public var feederPageDelay: Duration
    /// Tempo massimo delle richieste brevi (capacità, stato, creazione, cancellazione).
    public var requestTimeout: Duration
    /// Tempo massimo di `NextDocument`: lo scanner risponde quando la pagina è acquisita.
    public var nextDocumentTimeout: Duration

    public init(
        busyStateAttempts: Int = 5,
        busyStateDelay: Duration = .seconds(2),
        createJobAttempts: Int = 6,
        createJobDelay: Duration = .seconds(1),
        maxRetryAfter: Duration = .seconds(10),
        nextDocumentAttempts: Int = 60,
        nextDocumentDelay: Duration = .seconds(1),
        feederPageDelay: Duration = .milliseconds(300),
        requestTimeout: Duration = .seconds(15),
        nextDocumentTimeout: Duration = .seconds(300)
    ) {
        self.busyStateAttempts = max(1, busyStateAttempts)
        self.busyStateDelay = busyStateDelay
        self.createJobAttempts = max(1, createJobAttempts)
        self.createJobDelay = createJobDelay
        self.maxRetryAfter = maxRetryAfter
        self.nextDocumentAttempts = max(1, nextDocumentAttempts)
        self.nextDocumentDelay = nextDocumentDelay
        self.feederPageDelay = feederPageDelay
        self.requestTimeout = requestTimeout
        self.nextDocumentTimeout = nextDocumentTimeout
    }

    public static let `default` = ESCLRetryPolicy()
}

/// Capacità già lette, per dispositivo, con l'endpoint effettivo (dopo reindirizzamenti e ripieghi).
actor ESCLCapabilitiesCache {
    struct Entry: Sendable {
        var capabilities: ESCLCapabilities
        var endpoint: ESCLEndpointState
    }

    private var entries: [String: Entry] = [:]

    func entry(for key: String) -> Entry? { entries[key] }
    func store(_ entry: Entry, for key: String) { entries[key] = entry }
}

/// Motore eSCL/AirScan: HTTP + XML verso `/eSCL` (o il percorso annunciato in `rs`).
public struct ESCLScanEngine: ScanEngine {
    public let kind: ScannerProtocolKind = .escl

    private let transport: any HTTPTransport
    private let browser: (any ESCLServiceBrowser)?
    private let diagnostics: DiagnosticSession?
    private let policy: ESCLRetryPolicy
    private let sleep: @Sendable (Duration) async throws -> Void
    private let cache = ESCLCapabilitiesCache()

    public init(
        transport: any HTTPTransport,
        browser: (any ESCLServiceBrowser)?,
        diagnostics: DiagnosticSession? = nil,
        policy: ESCLRetryPolicy = .default,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.transport = transport
        self.browser = browser
        self.diagnostics = diagnostics
        self.policy = policy
        self.sleep = sleep
    }

    public func discoveryEvents() -> AsyncStream<DiscoveryEvent> {
        guard let browser else { return AsyncStream { $0.finish() } }
        return browser.events()
    }

    public func capabilities(of device: ScannerDevice) async throws(ScanError) -> ScannerCapabilities {
        guard device.protocolKind == .escl else { throw .noEngineAvailable }
        let log = await diagnostics?.current
        return try await escl(device, log: log).capabilities.scannerCapabilities
    }

    /// Chiave della cache: dispositivo ed endpoint annunciato (se cambia indirizzo si rilegge).
    private static func cacheKey(_ device: ScannerDevice) -> String {
        "\(device.id.rawValue)|\(device.endpoint)"
    }

    /// Capacità eSCL e client pronto sull'endpoint effettivo, dalla cache se già lette.
    private func escl(_ device: ScannerDevice, log: DiagnosticLog?) async throws(ScanError) -> (capabilities: ESCLCapabilities, client: ESCLClient) {
        let key = Self.cacheKey(device)
        if let entry = await cache.entry(for: key) {
            return (entry.capabilities, makeClient(entry.endpoint, log: log))
        }
        let client = makeClient(try ESCLEndpointState(endpoint: device.endpoint), log: log)
        let capabilities = try await client.capabilities()
        await cache.store(.init(capabilities: capabilities, endpoint: await client.endpoint), for: key)
        await log?.note("eSCL: capacità di \(capabilities.makeAndModel ?? device.name), versione \(capabilities.version ?? "non indicata"), piano \(capabilities.platen != nil ? "sì" : "no"), alimentatore \(capabilities.inputCaps(for: .feeder) != nil ? "sì" : "no")")
        return (capabilities, client)
    }

    private func makeClient(_ endpoint: ESCLEndpointState, log: DiagnosticLog?) -> ESCLClient {
        ESCLClient(
            endpoint: endpoint,
            transport: transport,
            log: log,
            requestTimeout: policy.requestTimeout,
            nextDocumentTimeout: policy.nextDocumentTimeout
        )
    }

    // MARK: Scansione

    public func scan(_ device: ScannerDevice, settings: ScanSettings) -> AsyncThrowingStream<ScanEvent, any Error> {
        let engine = self
        return AsyncThrowingStream { continuation in
            let task = Task {
                do throws(ScanError) {
                    let count = try await engine.performScan(device, settings: settings) { continuation.yield($0) }
                    continuation.yield(.finished(pageCount: count))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: Task.isCancelled ? ScanError.cancelled : error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// Attesa interrompibile: la cancellazione diventa `.cancelled`.
    private func pause(_ duration: Duration) async throws(ScanError) {
        if Task.isCancelled { throw .cancelled }
        guard duration > .zero else { return }
        do { try await sleep(duration) } catch { throw .cancelled }
        if Task.isCancelled { throw .cancelled }
    }

    private func performScan(
        _ device: ScannerDevice,
        settings: ScanSettings,
        emit: @escaping @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> Int {
        guard device.protocolKind == .escl else { throw .noEngineAvailable }
        let log = await diagnostics?.current
        await log?.note("eSCL: scansione su \(device.name), richiesta: sorgente \(settings.source.rawValue), \(settings.colorMode.rawValue), \(settings.resolution) DPI, \(settings.paperSize.rawValue)")

        // a. Capacità e richiesta adattata alla sorgente.
        emit(.progress(fraction: nil, message: "Collegamento a \(device.name)…"))
        let (capabilities, client) = try await escl(device, log: log)
        let request = try ESCLScanRequest(settings: settings, capabilities: capabilities)
        await log?.note("eSCL: impostazioni adattate: \(request.summary)")

        // a. Stato prima di cominciare.
        try await checkStatusBeforeScan(client: client, source: settings.source, log: log, emit: emit)

        // b. Creazione del lavoro.
        emit(.progress(fraction: nil, message: "Avvio della scansione…"))
        let jobPath = try await createJob(client: client, request: request, log: log, emit: emit)

        // c. Pagine; d. pulizia su errore o annullamento.
        do throws(ScanError) {
            return try await downloadPages(client: client, jobPath: jobPath, request: request, log: log, emit: emit)
        } catch {
            let cancelled = Task.isCancelled || error == .cancelled
            await log?.note("eSCL: interruzione dopo la creazione del lavoro — \(cancelled ? "annullata" : error.localizedDescription); cancello il lavoro")
            await Self.deleteDetached(client: client, jobPath: jobPath, log: log)
            throw cancelled ? .cancelled : error
        }
    }

    /// Legge lo stato: blocca subito se l'alimentatore è vuoto, inceppato o aperto; attende se lo scanner
    /// è occupato. Se lo stato non si legge si prosegue lo stesso.
    private func checkStatusBeforeScan(
        client: ESCLClient,
        source: ScanSource,
        log: DiagnosticLog?,
        emit: @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) {
        for attempt in 1...policy.busyStateAttempts {
            if Task.isCancelled { throw .cancelled }
            let status: ESCLStatus
            do throws(ScanError) {
                status = try await client.status()
            } catch {
                if error == .cancelled || Task.isCancelled { throw .cancelled }
                await log?.note("eSCL: stato non leggibile (\(error.localizedDescription)), proseguo lo stesso")
                return
            }
            if source == .feeder, let adf = status.adfState, let blocking = adf.blockingError {
                await log?.note("eSCL: alimentatore in stato \(adf), scansione non avviata")
                throw blocking
            }
            switch status.state {
            case .processing, .testing:
                guard attempt < policy.busyStateAttempts else {
                    await log?.note("eSCL: scanner ancora occupato dopo \(attempt) letture dello stato")
                    throw .busy
                }
                emit(.progress(fraction: nil, message: "Lo scanner è occupato, nuovo tentativo tra poco (\(attempt + 1) di \(policy.busyStateAttempts))…"))
                try await pause(policy.busyStateDelay)
            case .stopped, .down:
                await log?.note("eSCL: scanner in stato \(status.state), provo comunque a creare il lavoro")
                return
            default:
                return
            }
        }
    }

    /// `POST ScanJobs` con nuovi tentativi su 503 e un solo ripiego sulla richiesta minima su 400/409.
    private func createJob(
        client: ESCLClient,
        request: ESCLScanRequest,
        log: DiagnosticLog?,
        emit: @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> String {
        var minimal = false
        var busyAttempts = 0
        while true {
            if Task.isCancelled { throw .cancelled }
            let xml = request.xml(minimal: minimal)
            await log?.note("eSCL: invio ScanSettings\(minimal ? " (variante minima)" : ""):\n\(String(decoding: xml, as: UTF8.self))")
            switch try await client.createJob(xml) {
            case let .created(jobPath):
                return jobPath
            case let .busy(retryAfter):
                busyAttempts += 1
                guard busyAttempts < policy.createJobAttempts else {
                    await log?.note("eSCL: scanner occupato (503) dopo \(busyAttempts) tentativi")
                    throw .busy
                }
                let wait = retryAfter.map { min($0, policy.maxRetryAfter) } ?? policy.createJobDelay * busyAttempts
                await log?.note("eSCL: 503 alla creazione, nuovo tentativo tra \(wait)")
                emit(.progress(fraction: nil, message: "Lo scanner è occupato, nuovo tentativo (\(busyAttempts + 1) di \(policy.createJobAttempts))…"))
                try await pause(wait)
            case let .rejected(status):
                if !minimal {
                    await log?.note("eSCL: richiesta rifiutata (HTTP \(status)), riprovo con la variante minima")
                    minimal = true
                    continue
                }
                await log?.note("eSCL: anche la richiesta minima è stata rifiutata (HTTP \(status))")
                if request.source == .feeder, let adfError = await adfFailure(client: client, log: log) {
                    throw adfError
                }
                throw .unsupportedSetting("lo scanner ha rifiutato le impostazioni di scansione richieste (HTTP \(status))")
            }
        }
    }

    /// Scarica le pagine. Dal piano una sola; dall'alimentatore fino a 404/410.
    private func downloadPages(
        client: ESCLClient,
        jobPath: String,
        request: ESCLScanRequest,
        log: DiagnosticLog?,
        emit: @escaping @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> Int {
        let feeder = request.source == .feeder
        var pageCount = 0
        var notReady = 0
        while true {
            if Task.isCancelled { throw .cancelled }
            if notReady == 0 {
                emit(.progress(fraction: nil, message: "Acquisizione pagina \(pageCount + 1)…"))
            }
            let result: ESCLClient.DocumentResult
            do throws(ScanError) {
                result = try await client.nextDocument(jobPath: jobPath)
            } catch {
                if error == .cancelled || Task.isCancelled { throw .cancelled }
                await log?.note("eSCL: errore su NextDocument dopo \(pageCount) pagine — \(error.localizedDescription)")
                if pageCount > 0 || feeder, let adfError = await adfFailure(client: client, log: log) {
                    throw adfError
                }
                throw error
            }
            switch result {
            case let .page(data, type):
                notReady = 0
                let page = ScannedPage(index: pageCount, image: .encoded(data, type), resolution: request.resolution)
                pageCount += 1
                emit(.page(page))
                if !feeder {
                    // Piano: una sola pagina. Un'altra richiesta potrebbe avviare una seconda scansione.
                    await log?.note("eSCL: pagina dal piano ricevuta, chiudo il lavoro")
                    _ = try? await client.deleteJob(jobPath: jobPath)
                    emit(.progress(fraction: 1, message: "Completato"))
                    return pageCount
                }
                emit(.progress(fraction: nil, message: "Pagina \(pageCount) acquisita, attendo la successiva…"))
                try await pause(policy.feederPageDelay)
            case let .notReady(retryAfter):
                notReady += 1
                guard notReady < policy.nextDocumentAttempts else {
                    await log?.note("eSCL: pagina non pronta dopo \(notReady) tentativi")
                    throw .timeout
                }
                if notReady == 1 {
                    emit(.progress(fraction: nil, message: "Lo scanner sta ancora acquisendo la pagina \(pageCount + 1)…"))
                }
                try await pause(retryAfter.map { min($0, policy.maxRetryAfter) } ?? policy.nextDocumentDelay)
            case let .finished(status):
                await log?.note("eSCL: fine dei documenti (HTTP \(status)) dopo \(pageCount) pagine")
                guard pageCount > 0 else {
                    if feeder, let adfError = await adfFailure(client: client, log: log) { throw adfError }
                    throw .protocolViolation("lo scanner non ha inviato pagine")
                }
                emit(.progress(fraction: 1, message: "Completato"))
                return pageCount
            }
        }
    }

    /// Rilegge lo stato per spiegare un'interruzione: alimentatore vuoto, inceppato o aperto.
    private func adfFailure(client: ESCLClient, log: DiagnosticLog?) async -> ScanError? {
        guard !Task.isCancelled else { return nil }
        guard let status = try? await client.status() else {
            await log?.note("eSCL: stato non leggibile dopo l'errore")
            return nil
        }
        return status.adfState?.failureError
    }

    /// Cancella il lavoro in un task separato (quello corrente può essere annullato) e ne attende la fine.
    private static func deleteDetached(client: ESCLClient, jobPath: String, log: DiagnosticLog?) async {
        let task = Task.detached {
            do throws(ScanError) {
                let status = try await client.deleteJob(jobPath: jobPath)
                await log?.note("eSCL: DELETE del lavoro → HTTP \(status)")
            } catch {
                await log?.note("eSCL: DELETE del lavoro non riuscito — \(error.localizedDescription)")
            }
        }
        await task.value
    }
}

#if canImport(Network) && canImport(dnssd)
extension ESCLScanEngine {
    /// Motore reale: HTTP/1.1 nostro sopra Network.framework (anche TLS con certificato autofirmato)
    /// e scoperta Bonjour su `_uscan._tcp` e `_uscans._tcp`.
    public init(diagnostics: DiagnosticSession? = nil) {
        // L'attesa in ricezione supera quella predefinita: a risoluzioni alte lo scanner può
        // restare a lungo in silenzio prima di inviare la pagina; il limite vero è il timeout HTTP.
        let connector = NetworkByteStreamConnector(receiveTimeout: .seconds(300))
        self.init(transport: HTTPClient(connector: connector), browser: BonjourESCLBrowser(), diagnostics: diagnostics)
    }
}
#endif
