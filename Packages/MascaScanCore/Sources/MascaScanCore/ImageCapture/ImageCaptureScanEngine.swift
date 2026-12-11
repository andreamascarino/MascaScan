#if canImport(ImageCaptureCore)
import Foundation
@preconcurrency import ImageCaptureCore

/// Attese massime del motore ImageCaptureCore. Ogni passo ne ha una: il motore non deve mai restare
/// appeso, perché nessuno potrà provarlo prima dell'uso.
struct ImageCaptureTimeouts: Sendable {
    /// Attesa perché il dispositivo compaia nel browser (anche a ricerca appena avviata).
    var deviceLookup: Duration = .seconds(10)
    /// Attesa perché un'altra operazione nostra sullo stesso dispositivo finisca.
    var deviceLock: Duration = .seconds(60)
    /// Apertura della sessione per la scansione.
    var open: Duration = .seconds(30)
    /// Apertura della sessione per leggere le capacità (più breve: l'utente sta aspettando il pannello).
    var capabilitiesOpen: Duration = .seconds(15)
    /// Attesa di `deviceDidBecomeReady` dopo l'apertura (se non arriva si prosegue lo stesso).
    var ready: Duration = .seconds(5)
    /// Selezione dell'unità funzionale.
    var select: Duration = .seconds(20)
    /// Silenzio massimo durante la scansione (nessun file né evento).
    var inactivity: Duration = .seconds(180)
    /// Dopo la fine dichiarata senza pagine, attesa di un file in ritardo.
    var lateFile: Duration = .seconds(3)
    /// Attesa della conferma dopo `cancelScan`.
    var cancel: Duration = .seconds(10)
    /// Chiusura della sessione.
    var close: Duration = .seconds(5)

    static let standard = ImageCaptureTimeouts()
}

/// Motore di ripiego: usa gli scanner che macOS vede già con i suoi driver (USB, scanner di rete
/// gestiti dal sistema, condivisi). Lo stato vero sta in oggetti confinati al MainActor, perché
/// `ICDeviceBrowser` e i delegate lavorano sul thread principale.
public struct ImageCaptureScanEngine: ScanEngine {
    public let kind: ScannerProtocolKind = .imageCapture

    private let diagnostics: DiagnosticSession?
    private let timeouts: ImageCaptureTimeouts

    public init(diagnostics: DiagnosticSession? = nil) {
        self.init(diagnostics: diagnostics, timeouts: .standard)
    }

    init(diagnostics: DiagnosticSession?, timeouts: ImageCaptureTimeouts) {
        self.diagnostics = diagnostics
        self.timeouts = timeouts
    }

    public func discoveryEvents() -> AsyncStream<DiscoveryEvent> {
        let (stream, continuation) = AsyncStream<DiscoveryEvent>.makeStream()
        let token = UUID()
        Task { @MainActor in
            ImageCaptureHub.shared.addListener(token, continuation)
        }
        continuation.onTermination = { _ in
            Task { @MainActor in
                ImageCaptureHub.shared.removeListener(token)
            }
        }
        return stream
    }

    public func capabilities(of device: ScannerDevice) async throws(ScanError) -> ScannerCapabilities {
        guard device.protocolKind == .imageCapture else { throw .noEngineAvailable }
        let log = await diagnostics?.current
        return try await ImageCaptureOperations.capabilities(of: device, log: log, timeouts: timeouts)
    }

    public func scan(_ device: ScannerDevice, settings: ScanSettings) -> AsyncThrowingStream<ScanEvent, any Error> {
        let diagnostics = self.diagnostics
        let timeouts = self.timeouts
        return AsyncThrowingStream { continuation in
            let task = Task { @MainActor in
                let log = await diagnostics?.current
                do throws(ScanError) {
                    let count = try await ImageCaptureOperations.scan(
                        device, settings: settings, log: log, timeouts: timeouts
                    ) { continuation.yield($0) }
                    continuation.yield(.finished(pageCount: count))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

// MARK: - Contenitore per passare oggetti ImageCaptureCore al thread principale

/// Gli oggetti ImageCaptureCore non sono `Sendable`; li si porta solo dal delegate al thread
/// principale, dove vengono usati.
struct UncheckedBox<Value>: @unchecked Sendable {
    let value: Value
}

/// Esegue sul thread principale, nell'ordine di arrivo, qualunque sia il thread del delegate.
private func onMainThread(_ work: @escaping @MainActor @Sendable () -> Void) {
    DispatchQueue.main.async {
        MainActor.assumeIsolated { work() }
    }
}

// MARK: - Scoperta

/// Unico `ICDeviceBrowser` del processo: tiene l'elenco degli scanner e lo distribuisce ai flussi
/// di scoperta. Serializza anche le operazioni sullo stesso dispositivo.
@MainActor
final class ImageCaptureHub: NSObject, ICDeviceBrowserDelegate {
    static let shared = ImageCaptureHub()

    private var browser: ICDeviceBrowser?
    private var scanners: [ScannerID: ICScannerDevice] = [:]
    private var devices: [ScannerID: ScannerDevice] = [:]
    private var listeners: [UUID: AsyncStream<DiscoveryEvent>.Continuation] = [:]
    private var lockedDevices: Set<ScannerID> = []

    override init() {
        super.init()
    }

    /// Avvia la ricerca una volta sola; poi resta attiva (costa poco e tiene l'elenco aggiornato).
    func startIfNeeded() {
        guard browser == nil else { return }
        let browser = ICDeviceBrowser()
        browser.delegate = self
        let raw = ICDeviceTypeMask.scanner.rawValue
            | ICDeviceLocationTypeMask.local.rawValue
            | ICDeviceLocationTypeMask.shared.rawValue
            | ICDeviceLocationTypeMask.bonjour.rawValue
        let mask: ICDeviceTypeMask? = ICDeviceTypeMask(rawValue: raw)
        browser.browsedDeviceTypeMask = mask ?? .scanner
        browser.start()
        self.browser = browser
    }

    func addListener(_ token: UUID, _ continuation: AsyncStream<DiscoveryEvent>.Continuation) {
        listeners[token] = continuation
        for device in devices.values {
            continuation.yield(.appeared(device))
        }
        startIfNeeded()
    }

    func removeListener(_ token: UUID) {
        listeners[token] = nil
    }

    /// Lo scanner con questo identificatore; se non c'è ancora, lo aspetta fino a `timeout`.
    func scanner(for id: ScannerID, timeout: Duration) async -> ICScannerDevice? {
        startIfNeeded()
        let deadline = ContinuousClock.now + timeout
        while true {
            if let scanner = scanners[id] { return scanner }
            if Task.isCancelled || ContinuousClock.now >= deadline { return nil }
            try? await Task.sleep(for: .milliseconds(200))
        }
    }

    /// Prenota il dispositivo per un'operazione; `false` se resta occupato oltre `timeout`.
    func acquire(_ id: ScannerID, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while lockedDevices.contains(id) {
            if Task.isCancelled || ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        lockedDevices.insert(id)
        return true
    }

    func release(_ id: ScannerID) {
        lockedDevices.remove(id)
    }

    private func broadcast(_ event: DiscoveryEvent) {
        for continuation in listeners.values {
            continuation.yield(event)
        }
    }

    private func handleAdd(_ device: ICDevice) {
        guard let scanner = device as? ICScannerDevice else { return }
        let rawName: String? = scanner.name
        let rawUUID: String? = scanner.uuidString
        let name = rawName.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? "Scanner"
        let key = ImageCaptureMapping.deviceKey(name: name, uuid: rawUUID)
        let id = ScannerID(key)
        // Gli alias (nome ripulito e UUID) uniscono questa voce a quella eSCL dello stesso scanner.
        let candidates = ImageCaptureMapping.aliasCandidates(name: name, uuid: rawUUID)
        var aliases = Set(candidates.names.map { ScannerDevice.nameAlias($0) })
        if let uuid = candidates.uuid { aliases.insert(ScannerDevice.uuidAlias(uuid)) }
        let device = ScannerDevice(
            id: id,
            name: name,
            model: nil,
            protocolKind: .imageCapture,
            endpoint: .local(identifier: key),
            physicalKey: key,
            aliases: aliases
        )
        scanners[id] = scanner
        devices[id] = device
        broadcast(.appeared(device))
    }

    private func handleRemove(_ device: ICDevice) {
        guard let id = scanners.first(where: { $0.value === device })?.key else { return }
        scanners[id] = nil
        devices[id] = nil
        broadcast(.disappeared(id))
    }

    // Delegate: può essere chiamato su qualunque thread; si passa al principale nell'ordine di arrivo.

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        let box = UncheckedBox(value: device)
        onMainThread { [weak self] in self?.handleAdd(box.value) }
    }

    nonisolated func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        let box = UncheckedBox(value: device)
        onMainThread { [weak self] in self?.handleRemove(box.value) }
    }
}

// MARK: - Sessione con un singolo scanner

/// Delegate di un `ICScannerDevice` per la durata di un'operazione. Trasforma le chiamate del
/// delegate in eventi da attendere con un tempo massimo.
@MainActor
final class ImageCaptureSession: NSObject, ICScannerDeviceDelegate {
    enum Event: Sendable {
        case opened(ScanError?)
        case closed
        case ready
        case available
        case selected(ScanError?)
        case file(URL)
        case completed(ScanError?)
        case removed
        case deviceError(ScanError)
    }

    enum Wait: Sendable {
        case event(Event)
        case timedOut
        case cancelled
    }

    let scanner: ICScannerDevice
    private var buffer: [Event] = []
    private var waiter: CheckedContinuation<Wait, Never>?
    private var waiterTimeout: Task<Void, Never>?
    private var waiterToken = 0
    private(set) var isReady = false
    private(set) var lastDeviceError: ScanError?

    init(scanner: ICScannerDevice) {
        self.scanner = scanner
        super.init()
    }

    /// Prossimo evento, oppure `.timedOut` dopo `timeout`, oppure `.cancelled` se il task viene
    /// annullato (solo con `honorCancellation`, che si spegne per i passi di pulizia).
    func next(timeout: Duration, honorCancellation: Bool = true) async -> Wait {
        if !buffer.isEmpty { return .event(buffer.removeFirst()) }
        if honorCancellation, Task.isCancelled { return .cancelled }
        waiterToken &+= 1
        let token = waiterToken
        guard honorCancellation else {
            return await suspend(token: token, timeout: timeout)
        }
        return await withTaskCancellationHandler {
            await suspend(token: token, timeout: timeout)
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.finishWait(token: token, with: .cancelled)
            }
        }
    }

    private func suspend(token: Int, timeout: Duration) async -> Wait {
        await withCheckedContinuation { (continuation: CheckedContinuation<Wait, Never>) in
            waiter = continuation
            waiterTimeout = Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.finishWait(token: token, with: .timedOut)
            }
        }
    }

    private func finishWait(token: Int, with result: Wait) {
        guard token == waiterToken, let waiter else { return }
        self.waiter = nil
        waiterTimeout?.cancel()
        waiterTimeout = nil
        waiter.resume(returning: result)
    }

    private func push(_ event: Event) {
        switch event {
        case .ready: isReady = true
        case let .deviceError(error): lastDeviceError = error
        default: break
        }
        if let waiter {
            self.waiter = nil
            waiterTimeout?.cancel()
            waiterTimeout = nil
            waiter.resume(returning: .event(event))
        } else {
            buffer.append(event)
        }
    }

    nonisolated private func post(_ event: Event) {
        onMainThread { [weak self] in self?.push(event) }
    }

    // MARK: ICDeviceDelegate

    nonisolated func didRemove(_ device: ICDevice) {
        post(.removed)
    }

    nonisolated func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) {
        post(.opened(error.map(ImageCaptureMapping.scanError(from:))))
    }

    nonisolated func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {
        post(.closed)
    }

    nonisolated func deviceDidBecomeReady(_ device: ICDevice) {
        post(.ready)
    }

    nonisolated func device(_ device: ICDevice, didEncounterError error: (any Error)?) {
        guard let error else { return }
        post(.deviceError(ImageCaptureMapping.scanError(from: error)))
    }

    // MARK: ICScannerDeviceDelegate

    nonisolated func scannerDeviceDidBecomeAvailable(_ scanner: ICScannerDevice) {
        post(.available)
    }

    nonisolated func scannerDevice(_ scanner: ICScannerDevice, didSelect functionalUnit: ICScannerFunctionalUnit, error: (any Error)?) {
        post(.selected(error.map(ImageCaptureMapping.scanError(from:))))
    }

    nonisolated func scannerDevice(_ scanner: ICScannerDevice, didScanTo url: URL) {
        post(.file(url))
    }

    nonisolated func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: (any Error)?) {
        post(.completed(error.map(ImageCaptureMapping.scanError(from:))))
    }
}

// MARK: - Operazioni

@MainActor
enum ImageCaptureOperations {

    // MARK: Capacità

    static func capabilities(
        of device: ScannerDevice,
        log: DiagnosticLog?,
        timeouts: ImageCaptureTimeouts
    ) async throws(ScanError) -> ScannerCapabilities {
        let fallback = ScannerCapabilities(
            sources: [.flatbed],
            colorModes: ColorMode.allCases,
            resolutions: ImageCaptureMapping.fallbackResolutions,
            flatbedPaperSizes: []
        )
        await log?.note("ImageCapture: lettura capacità di \(device.name) (\(device.id))")
        guard let scanner = await ImageCaptureHub.shared.scanner(for: device.id, timeout: timeouts.deviceLookup) else {
            if Task.isCancelled { throw .cancelled }
            await log?.note("ImageCapture: dispositivo \(device.id) non trovato")
            throw .deviceNotFound(device.name)
        }
        let hub = ImageCaptureHub.shared
        guard await hub.acquire(device.id, timeout: timeouts.deviceLock) else {
            if Task.isCancelled { throw .cancelled }
            await log?.note("ImageCapture: dispositivo occupato da un'altra operazione, capacità predefinite")
            return fallback
        }
        defer { hub.release(device.id) }

        let session = ImageCaptureSession(scanner: scanner)
        do throws(ScanError) {
            try await open(session, timeout: timeouts.capabilitiesOpen, log: log)
            await waitReady(session, timeout: timeouts.ready, log: log)
            let capabilities = readCapabilities(scanner) ?? fallback
            await log?.note("ImageCapture: capacità — sorgenti \(capabilities.sources.map(\.rawValue)), risoluzioni \(capabilities.resolutions), formati piano \(capabilities.flatbedPaperSizes.map(\.rawValue))")
            await close(session, timeout: timeouts.close, log: log)
            return capabilities
        } catch {
            await close(session, timeout: timeouts.close, log: log)
            if error == .cancelled || Task.isCancelled { throw .cancelled }
            await log?.note("ImageCapture: capacità non leggibili (\(error.localizedDescription)), uso quelle predefinite")
            return fallback
        }
    }

    private static func readCapabilities(_ scanner: ICScannerDevice) -> ScannerCapabilities? {
        let types = unitTypes(of: scanner)
        let sources = ImageCaptureMapping.sources(fromUnitTypes: types)
        let selected: ICScannerFunctionalUnit? = scanner.selectedFunctionalUnit
        guard let unit = selected else {
            return ScannerCapabilities(sources: sources, resolutions: ImageCaptureMapping.fallbackResolutions)
        }
        let resolutions = ImageCaptureMapping.resolutionChoices(
            supported: Array(unit.supportedResolutions),
            preferred: Array(unit.preferredResolutions)
        )
        var paperSizes: [PaperSize] = []
        if unit.type.rawValue == ImageCaptureMapping.FunctionalUnitRaw.flatbed {
            let size = physicalSizeMM(unit)
            paperSizes = ImageCaptureMapping.paperSizesFitting(widthMM: size?.width, heightMM: size?.height)
        }
        return ScannerCapabilities(
            sources: sources,
            colorModes: ColorMode.allCases,
            resolutions: resolutions,
            flatbedPaperSizes: paperSizes
        )
    }

    // MARK: Scansione

    static func scan(
        _ device: ScannerDevice,
        settings: ScanSettings,
        log: DiagnosticLog?,
        timeouts: ImageCaptureTimeouts,
        emit: @escaping @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> Int {
        guard device.protocolKind == .imageCapture else { throw .noEngineAvailable }
        await log?.note("ImageCapture: scansione su \(device.name) (\(device.id)), sorgente \(settings.source.rawValue), \(settings.colorMode.rawValue), \(settings.resolution) DPI, \(settings.paperSize.rawValue)")

        emit(.progress(fraction: nil, message: "Ricerca di \(device.name)…"))
        let hub = ImageCaptureHub.shared
        guard let scanner = await hub.scanner(for: device.id, timeout: timeouts.deviceLookup) else {
            if Task.isCancelled { throw .cancelled }
            await log?.note("ImageCapture: dispositivo \(device.id) non trovato")
            throw .deviceNotFound(device.name)
        }
        guard await hub.acquire(device.id, timeout: timeouts.deviceLock) else {
            if Task.isCancelled { throw .cancelled }
            throw .busy
        }
        defer { hub.release(device.id) }

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("MascaScan-ImageCapture-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw .io("impossibile creare la cartella temporanea: \(error.localizedDescription)")
        }
        defer { try? FileManager.default.removeItem(at: folder) }

        let session = ImageCaptureSession(scanner: scanner)
        do throws(ScanError) {
            let count = try await performScan(
                session, settings: settings, folder: folder, log: log, timeouts: timeouts, emit: emit
            )
            await close(session, timeout: timeouts.close, log: log)
            emit(.progress(fraction: 1, message: "Completato"))
            return count
        } catch {
            await log?.note("ImageCapture: errore — \(error.localizedDescription)")
            await close(session, timeout: timeouts.close, log: log)
            throw Task.isCancelled ? .cancelled : error
        }
    }

    private static func performScan(
        _ session: ImageCaptureSession,
        settings: ScanSettings,
        folder: URL,
        log: DiagnosticLog?,
        timeouts: ImageCaptureTimeouts,
        emit: @escaping @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> Int {
        let scanner = session.scanner

        emit(.progress(fraction: nil, message: "Apertura della sessione con lo scanner…"))
        try await open(session, timeout: timeouts.open, log: log)
        await waitReady(session, timeout: timeouts.ready, log: log)

        // Unità funzionale.
        let types = unitTypes(of: scanner)
        await log?.note("ImageCapture: unità disponibili \(types)")
        let available = ImageCaptureMapping.sources(fromUnitTypes: types)
        guard available.contains(settings.source) else {
            throw .unsupportedSetting(settings.source == .feeder
                ? "questo scanner non ha l'alimentatore automatico"
                : "questo scanner non ha il piano di scansione")
        }
        emit(.progress(fraction: nil, message: "Selezione: \(settings.source.displayName)…"))
        let unit = try await select(settings.source, session: session, timeouts: timeouts, log: log)

        // Impostazioni.
        let applied = configure(unit, scanner: scanner, settings: settings, folder: folder)
        await log?.note("ImageCapture: impostazioni applicate — \(applied.summary)")
        if let feeder = unit as? ICScannerFunctionalUnitDocumentFeeder {
            await log?.note("ImageCapture: alimentatore, documento caricato secondo il driver: \(feeder.documentLoaded)")
        }

        // Acquisizione.
        emit(.progress(fraction: nil, message: "Acquisizione in corso…"))
        await log?.note("ImageCapture: requestScan")
        scanner.requestScan()

        var count = 0
        while true {
            switch await session.next(timeout: timeouts.inactivity) {
            case .timedOut:
                await log?.note("ImageCapture: nessuna attività per troppo tempo, annullo")
                scanner.cancelScan()
                _ = await waitForCompletion(session, timeout: timeouts.cancel)
                throw .timeout
            case .cancelled:
                await log?.note("ImageCapture: annullamento richiesto, cancelScan")
                scanner.cancelScan()
                _ = await waitForCompletion(session, timeout: timeouts.cancel)
                throw .cancelled
            case let .event(event):
                switch event {
                case let .file(url):
                    let page = try await receive(url, index: count, folder: folder, resolution: applied.resolution, log: log)
                    count += 1
                    emit(.page(page))
                    emit(.progress(fraction: nil, message: "Pagina \(count) acquisita…"))
                case let .completed(error):
                    if let error { await log?.note("ImageCapture: scansione terminata con errore — \(error.localizedDescription)") }
                    else { await log?.note("ImageCapture: scansione terminata") }
                    // Qualche driver consegna il file subito dopo la fine dichiarata.
                    count += try await drainLateFiles(
                        session, startIndex: count, folder: folder, resolution: applied.resolution,
                        wait: count == 0 ? timeouts.lateFile : .zero, log: log, emit: emit
                    )
                    return try outcome(count: count, error: error, source: settings.source, lastDeviceError: session.lastDeviceError)
                case .removed:
                    throw .unreachable("lo scanner non è più disponibile")
                case let .deviceError(error):
                    await log?.note("ImageCapture: il dispositivo segnala — \(error.localizedDescription)")
                default:
                    break
                }
            }
        }
    }

    /// Decide l'esito dopo la fine dichiarata dallo scanner.
    private static func outcome(count: Int, error: ScanError?, source: ScanSource, lastDeviceError: ScanError?) throws(ScanError) -> Int {
        if let error {
            // Con l'alimentatore, «carta finita» dopo almeno una pagina è la fine normale.
            if count > 0, error == .feederEmpty { return count }
            throw error
        }
        if count == 0 {
            if let lastDeviceError { throw lastDeviceError }
            throw source == .feeder ? .feederEmpty : .io("lo scanner non ha inviato immagini")
        }
        return count
    }

    /// Raccoglie gli eventuali file arrivati dopo la fine. Con `wait == .zero` prende solo quelli già in coda.
    private static func drainLateFiles(
        _ session: ImageCaptureSession,
        startIndex: Int,
        folder: URL,
        resolution: Int,
        wait: Duration,
        log: DiagnosticLog?,
        emit: @escaping @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> Int {
        var received = 0
        let deadline = ContinuousClock.now + wait
        while true {
            let left = max(deadline - ContinuousClock.now, .milliseconds(1))
            guard case let .event(event) = await session.next(timeout: left) else { return received }
            if case let .file(url) = event {
                let page = try await receive(url, index: startIndex + received, folder: folder, resolution: resolution, log: log)
                received += 1
                emit(.page(page))
            }
        }
    }

    /// Legge il file ricevuto, ne riconosce il formato e lo cancella.
    private static func receive(_ url: URL, index: Int, folder: URL, resolution: Int, log: DiagnosticLog?) async throws(ScanError) -> ScannedPage {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            await log?.note("ImageCapture: file \(url.lastPathComponent) non leggibile — \(error.localizedDescription)")
            throw .io("impossibile leggere l'immagine ricevuta: \(error.localizedDescription)")
        }
        // Si cancella solo ciò che sta nella nostra cartella temporanea.
        if url.standardizedFileURL.path.hasPrefix(folder.standardizedFileURL.path) {
            try? FileManager.default.removeItem(at: url)
        } else {
            await log?.note("ImageCapture: il driver ha salvato fuori dalla cartella temporanea: \(url.path)")
        }
        guard let type = ImageCaptureMapping.imageType(of: data) else {
            await log?.note("ImageCapture: file \(url.lastPathComponent) di formato sconosciuto, \(data.count) byte")
            await log?.record(.received, data.prefix(64), label: "inizio file sconosciuto")
            throw .protocolViolation("formato dell'immagine ricevuta non riconosciuto")
        }
        await log?.note("ImageCapture: ricevuto \(url.lastPathComponent), \(type.rawValue), \(data.count) byte")
        return ScannedPage(index: index, image: .encoded(data, type), resolution: resolution)
    }

    // MARK: Passi della sessione

    private static func open(_ session: ImageCaptureSession, timeout: Duration, log: DiagnosticLog?) async throws(ScanError) {
        let scanner = session.scanner
        scanner.delegate = session
        if scanner.hasOpenSession {
            await log?.note("ImageCapture: sessione già aperta")
            return
        }
        await log?.note("ImageCapture: requestOpenSession")
        // Chiusura sincrona: in un contesto asincrono Swift sceglierebbe la variante `async throws`
        // (quella con completion), mentre qui serve quella che risponde tramite il delegate.
        let request: () -> Void = { scanner.requestOpenSession() }
        request()
        try await waitFor(session, timeout: timeout) { event in
            if case let .opened(error) = event {
                if let error { return .failure(error) }
                return .success(())
            }
            return nil
        }
        await log?.note("ImageCapture: sessione aperta")
    }

    /// Aspetta `deviceDidBecomeReady` per poco; se non arriva si prosegue (non tutti i driver lo mandano).
    private static func waitReady(_ session: ImageCaptureSession, timeout: Duration, log: DiagnosticLog?) async {
        if session.isReady { return }
        do throws(ScanError) {
            try await waitFor(session, timeout: timeout) { event in
                if case .ready = event { return .success(()) }
                return nil
            }
        } catch {
            await log?.note("ImageCapture: nessun segnale di dispositivo pronto (\(error.localizedDescription)), proseguo")
        }
    }

    private static func select(
        _ source: ScanSource,
        session: ImageCaptureSession,
        timeouts: ImageCaptureTimeouts,
        log: DiagnosticLog?
    ) async throws(ScanError) -> ICScannerFunctionalUnit {
        let scanner = session.scanner
        let wanted = ImageCaptureMapping.unitType(for: source)
        let current: ICScannerFunctionalUnit? = scanner.selectedFunctionalUnit
        if let current, current.type.rawValue == wanted {
            await log?.note("ImageCapture: unità \(wanted) già selezionata")
            return current
        }
        let type: ICScannerFunctionalUnitType? = ICScannerFunctionalUnitType(rawValue: wanted)
        guard let type else { throw .unsupportedSetting("unità di scansione sconosciuta") }
        await log?.note("ImageCapture: requestSelect unità \(wanted)")
        scanner.requestSelect(type)
        try await waitFor(session, timeout: timeouts.select) { event in
            if case let .selected(error) = event {
                if let error { return .failure(error) }
                return .success(())
            }
            return nil
        }
        let selected: ICScannerFunctionalUnit? = scanner.selectedFunctionalUnit
        guard let selected, selected.type.rawValue == wanted else {
            await log?.note("ImageCapture: dopo la selezione l'unità non è quella richiesta")
            throw .unsupportedSetting("impossibile selezionare \(source.displayName.lowercased())")
        }
        await log?.note("ImageCapture: unità \(wanted) selezionata")
        return selected
    }

    private struct Applied {
        var resolution: Int
        var summary: String
    }

    private static func configure(
        _ unit: ICScannerFunctionalUnit,
        scanner: ICScannerDevice,
        settings: ScanSettings,
        folder: URL
    ) -> Applied {
        var notes: [String] = []

        // Risoluzione: la più vicina tra le supportate.
        let supported = Array(unit.supportedResolutions)
        let resolution = ImageCaptureMapping.nearestResolution(settings.resolution, supported: supported)
        unit.resolution = resolution
        let effective = unit.resolution > 0 ? unit.resolution : resolution
        notes.append("risoluzione \(effective) DPI (richiesta \(settings.resolution))")

        // Tipo di pixel: RGB o grigi a 8 bit.
        let pixel = ImageCaptureMapping.pixelSetting(for: settings.colorMode)
        let pixelType: ICScannerPixelDataType? = ICScannerPixelDataType(rawValue: pixel.pixelDataTypeRaw)
        if let pixelType {
            unit.pixelDataType = pixelType
        }
        let depths = unit.supportedBitDepths
        if depths.isEmpty || depths.contains(Int(pixel.bitDepthRaw)) {
            let depth: ICScannerBitDepth? = ICScannerBitDepth(rawValue: pixel.bitDepthRaw)
            if let depth { unit.bitDepth = depth }
        }
        notes.append("pixel \(unit.pixelDataType.rawValue), profondità \(unit.bitDepth.rawValue)")

        // Area: formato carta limitato all'unità. Con l'alimentatore si preferisce il tipo di documento.
        var areaSet = false
        if let feeder = unit as? ICScannerFunctionalUnitDocumentFeeder {
            let raw = ImageCaptureMapping.documentTypeRaw(for: settings.paperSize)
            let documentType: ICScannerDocumentType? = ICScannerDocumentType(rawValue: raw)
            if feeder.supportedDocumentTypes.contains(Int(raw)), let documentType {
                feeder.documentType = documentType
                areaSet = true
                notes.append("documento \(raw)")
            }
        }
        if !areaSet {
            let physical = physicalSizeMM(unit)
            let area = ImageCaptureMapping.scanAreaMillimeters(
                paper: settings.paperSize, physicalWidthMM: physical?.width, physicalHeightMM: physical?.height
            )
            let unitRaw = unit.measurementUnit.rawValue
            if let width = ImageCaptureMapping.fromMillimeters(area.width, unitRaw: unitRaw, resolution: effective),
               let height = ImageCaptureMapping.fromMillimeters(area.height, unitRaw: unitRaw, resolution: effective),
               width > 0, height > 0 {
                unit.scanArea = NSRect(x: 0, y: 0, width: width, height: height)
                notes.append(String(format: "area %.1f × %.1f mm (unità %lu)", area.width, area.height, unitRaw))
            } else {
                notes.append("area non impostata (unità di misura \(unitRaw) sconosciuta)")
            }
        }

        // Trasferimento su file JPEG nella nostra cartella temporanea.
        scanner.transferMode = .fileBased
        scanner.downloadsDirectory = folder
        scanner.documentName = "MascaScan"
        scanner.documentUTI = "public.jpeg"
        notes.append("file JPEG in \(folder.lastPathComponent)")

        return Applied(resolution: effective, summary: notes.joined(separator: ", "))
    }

    /// Dopo `cancelScan`: aspetta la fine dichiarata, senza farsi interrompere dall'annullamento.
    private static func waitForCompletion(_ session: ImageCaptureSession, timeout: Duration) async -> Bool {
        do throws(ScanError) {
            try await waitFor(session, timeout: timeout, honorCancellation: false) { event in
                if case .completed = event { return .success(()) }
                return nil
            }
            return true
        } catch {
            return false
        }
    }

    /// Chiude la sessione se è aperta e stacca il delegate. Non lancia e non si fa interrompere.
    static func close(_ session: ImageCaptureSession, timeout: Duration, log: DiagnosticLog?) async {
        let scanner = session.scanner
        if scanner.hasOpenSession {
            await log?.note("ImageCapture: requestCloseSession")
            // Chiusura sincrona: in un contesto asincrono Swift sceglierebbe la variante `async throws`
            // (quella con completion), mentre qui serve quella che risponde tramite il delegate.
            let request: () -> Void = { scanner.requestCloseSession() }
            request()
            do throws(ScanError) {
                try await waitFor(session, timeout: timeout, honorCancellation: false) { event in
                    if case .closed = event { return .success(()) }
                    return nil
                }
                await log?.note("ImageCapture: sessione chiusa")
            } catch {
                await log?.note("ImageCapture: chiusura della sessione non confermata (\(error.localizedDescription))")
            }
        }
        if let delegate = scanner.delegate, delegate === session {
            scanner.delegate = nil
        }
    }

    /// Attende il primo evento per cui `match` dà un risultato, entro `timeout`.
    /// La rimozione del dispositivo interrompe sempre l'attesa.
    private static func waitFor(
        _ session: ImageCaptureSession,
        timeout: Duration,
        honorCancellation: Bool = true,
        match: (ImageCaptureSession.Event) -> Result<Void, ScanError>?
    ) async throws(ScanError) {
        let deadline = ContinuousClock.now + timeout
        while true {
            let left = deadline - ContinuousClock.now
            if left <= .zero { throw .timeout }
            switch await session.next(timeout: left, honorCancellation: honorCancellation) {
            case .timedOut:
                throw .timeout
            case .cancelled:
                throw .cancelled
            case let .event(event):
                if case .removed = event { throw .unreachable("lo scanner non è più disponibile") }
                if let result = match(event) {
                    switch result {
                    case .success: return
                    case let .failure(error): throw error
                    }
                }
            }
        }
    }

    // MARK: Letture di supporto

    private static func unitTypes(of scanner: ICScannerDevice) -> [UInt] {
        let types: [NSNumber]? = scanner.availableFunctionalUnitTypes
        return (types ?? []).map { $0.uintValue }
    }

    /// Dimensioni fisiche dell'unità in millimetri, se l'unità di misura è nota.
    private static func physicalSizeMM(_ unit: ICScannerFunctionalUnit) -> (width: Double, height: Double)? {
        let size = unit.physicalSize
        let unitRaw = unit.measurementUnit.rawValue
        let resolution = unit.resolution
        guard let width = ImageCaptureMapping.millimeters(Double(size.width), unitRaw: unitRaw, resolution: resolution),
              let height = ImageCaptureMapping.millimeters(Double(size.height), unitRaw: unitRaw, resolution: resolution)
        else { return nil }
        return (width, height)
    }
}
#endif
