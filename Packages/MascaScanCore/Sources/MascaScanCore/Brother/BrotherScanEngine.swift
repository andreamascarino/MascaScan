import Foundation

/// Fonte degli scanner Brother annunciati in rete (`_scanner._tcp`). Quella vera usa Bonjour;
/// i test ne usano una finta.
public protocol BrotherServiceBrowser: Sendable {
    /// Ogni chiamata restituisce un flusso nuovo, aperto finché la ricerca continua.
    func events() -> AsyncStream<DiscoveryEvent>
}

/// Motore Brother nativo: parla il protocollo di rete Brother sulla porta 54921.
/// Acquisisce sempre a colori in JPEG; scala di grigi e bianco e nero li ricava l'app.
public struct BrotherScanEngine: ScanEngine {
    public let kind: ScannerProtocolKind = .brother

    private let connector: any ByteStreamConnector
    private let browser: (any BrotherServiceBrowser)?
    private let diagnostics: DiagnosticSession?
    /// Tentativi di connessione in tutto (il primo più i nuovi tentativi).
    private let attempts: Int
    /// Attesa prima del nuovo tentativo n (1, 2, …): `retryDelay * n`.
    private let retryDelay: Duration
    private let connectTimeout: Duration

    public init(
        connector: any ByteStreamConnector,
        browser: (any BrotherServiceBrowser)?,
        diagnostics: DiagnosticSession? = nil,
        attempts: Int = 3,
        retryDelay: Duration = .seconds(2),
        connectTimeout: Duration = .seconds(5)
    ) {
        self.connector = connector
        self.browser = browser
        self.diagnostics = diagnostics
        self.attempts = max(1, attempts)
        self.retryDelay = retryDelay
        self.connectTimeout = connectTimeout
    }

    // MARK: Dispositivi

    /// Identificatore del dispositivo a partire dal nome del servizio Bonjour.
    public static func deviceID(serviceName: String) -> ScannerID {
        ScannerID("brother:\(serviceName)")
    }

    /// Costruisce il dispositivo da ciò che annuncia `_scanner._tcp`: nome del servizio, host risolto
    /// (`BRN….local`), porta e TXT (`button=T feeder=T flatbed=T`, eventualmente `ty`/`mdl`).
    public static func device(serviceName: String, host: String, port: Int, txt: [String: String]) -> ScannerDevice {
        func flag(_ key: String) -> Bool? {
            guard let value = txt.first(where: { $0.key.lowercased() == key })?.value else { return nil }
            switch value.uppercased() {
            case "T", "TRUE", "1", "Y", "YES": return true
            case "F", "FALSE", "0", "N", "NO": return false
            default: return nil
            }
        }
        func text(_ key: String) -> String? {
            guard let value = txt.first(where: { $0.key.lowercased() == key })?.value else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty ? nil : trimmed
        }
        return ScannerDevice(
            id: deviceID(serviceName: serviceName),
            name: serviceName,
            model: text("ty") ?? text("mdl") ?? text("product")?.trimmingCharacters(in: CharacterSet(charactersIn: "()")),
            protocolKind: .brother,
            endpoint: .network(host: host, port: port > 0 ? port : BrotherProtocol.port, useTLS: false, resourcePath: nil),
            physicalKey: host,
            hints: SourceHints(flatbed: flag("flatbed"), feeder: flag("feeder"), button: flag("button"))
        )
    }

    public func discoveryEvents() -> AsyncStream<DiscoveryEvent> {
        guard let browser else { return AsyncStream { $0.finish() } }
        return browser.events()
    }

    /// Capacità ricavate dagli indizi TXT, senza aprire connessioni (lo scanner rifiuta la porta per
    /// qualche secondo dopo molte connessioni brevi).
    public func capabilities(of device: ScannerDevice) async throws(ScanError) -> ScannerCapabilities {
        guard device.protocolKind == .brother else { throw .noEngineAvailable }
        var sources: [ScanSource] = []
        if device.hints.flatbed ?? true { sources.append(.flatbed) }
        if device.hints.feeder == true { sources.append(.feeder) }
        if sources.isEmpty { sources = [.flatbed] }
        return ScannerCapabilities(
            sources: sources,
            colorModes: ColorMode.allCases,
            resolutions: BrotherProtocol.resolutions,
            flatbedPaperSizes: [.a4, .a5, .letter]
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

    private func performScan(
        _ device: ScannerDevice,
        settings: ScanSettings,
        emit: @escaping @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> Int {
        guard case let .network(host, port, _, _) = device.endpoint else {
            throw .unsupportedSetting("il motore Brother lavora solo con scanner di rete")
        }
        let log = await diagnostics?.current
        let resolution = BrotherProtocol.nearestResolution(settings.resolution)
        await log?.note("Brother: scansione su \(device.name) (\(host):\(port)), sorgente richiesta \(settings.source.rawValue), \(resolution) DPI, \(settings.paperSize.rawValue)")

        emit(.progress(fraction: nil, message: "Connessione a \(device.name)…"))
        let client = try await connect(host: host, port: port, deviceName: device.name, log: log, emit: emit)
        do throws(ScanError) {
            emit(.progress(fraction: nil, message: "Preparazione dello scanner…"))
            let geometry = try await client.query(resolution: resolution)
            let useFeeder = geometry.source == .feeder
            switch (settings.source, geometry.source) {
            case (.feeder, .flatbed):
                throw .feederEmpty
            case (.flatbed, .feeder):
                emit(.progress(fraction: nil, message: "C'è carta nell'alimentatore: lo scanner acquisisce dall'ADF."))
            default:
                break
            }
            let region = BrotherProtocol.region(for: settings.paperSize, geometry: geometry)
            let expectedLines = useFeeder ? nil : region.height
            emit(.progress(fraction: useFeeder ? nil : 0, message: "Acquisizione pagina 1…"))

            let effectiveResolution = geometry.xResolution
            let pages = try await client.scan(
                resolution: geometry.xResolution,
                region: region,
                feeder: useFeeder,
                onPage: { page in
                    let scanned = ScannedPage(
                        index: page.index,
                        image: .encoded(page.jpeg, .jpeg),
                        resolution: effectiveResolution,
                        validLineCount: useFeeder ? page.lines : nil
                    )
                    emit(.page(scanned))
                    if useFeeder {
                        emit(.progress(fraction: nil, message: "Pagina \(page.index + 1) acquisita, attendo la successiva…"))
                    }
                },
                onProgress: { page, lines in
                    if let expectedLines, expectedLines > 0 {
                        emit(.progress(fraction: min(1, Double(lines) / Double(expectedLines)), message: "Acquisizione…"))
                    } else {
                        emit(.progress(fraction: nil, message: "Acquisizione pagina \(page + 1)…"))
                    }
                }
            )
            await client.close()
            emit(.progress(fraction: 1, message: "Completato"))
            return pages.count
        } catch {
            await log?.note("Brother: errore — \(error.localizedDescription)")
            await client.close()
            throw Task.isCancelled ? .cancelled : error
        }
    }

    /// Apre la connessione e legge il saluto, con nuovi tentativi solo per `.unreachable`, `.timeout` e `.busy`.
    private func connect(
        host: String,
        port: Int,
        deviceName: String,
        log: DiagnosticLog?,
        emit: @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> BrotherClient {
        var lastError: ScanError = .unreachable(host)
        for attempt in 1...attempts {
            if Task.isCancelled { throw .cancelled }
            if attempt > 1 {
                emit(.progress(fraction: nil, message: "Nuovo tentativo di connessione (\(attempt) di \(attempts))…"))
                do { try await Task.sleep(for: retryDelay * (attempt - 1)) } catch { throw .cancelled }
            }
            await log?.note("Brother: connessione a \(host):\(port), tentativo \(attempt) di \(attempts)")
            do throws(ScanError) {
                let stream = try await connector.connect(host: host, port: port, timeout: connectTimeout)
                let client = BrotherClient(stream: stream, log: log)
                do throws(ScanError) {
                    try await client.handshake()
                    return client
                } catch {
                    await client.close()
                    throw error
                }
            } catch {
                lastError = error
                await log?.note("Brother: tentativo \(attempt) fallito — \(error.localizedDescription)")
                switch error {
                case .unreachable, .timeout, .busy: continue
                default: throw error
                }
            }
        }
        throw lastError
    }
}

#if canImport(Network)
extension BrotherScanEngine {
    /// Motore reale: TCP con Network.framework e scoperta Bonjour su `_scanner._tcp`.
    public init(diagnostics: DiagnosticSession? = nil) {
        self.init(connector: NetworkByteStreamConnector(), browser: BonjourBrotherBrowser(), diagnostics: diagnostics)
    }
}
#endif
