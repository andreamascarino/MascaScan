import Foundation

/// Una voce dell'elenco scanner: un dispositivo fisico, con il motore preferito e le alternative.
public struct ScannerEntry: Identifiable, Sendable, Hashable {
    public var id: String { physicalKey }
    public let physicalKey: String
    /// Tutti i modi di raggiungere il dispositivo, ordinati per priorità di motore.
    public let devices: [ScannerDevice]

    public var preferred: ScannerDevice { devices[0] }
    public var displayName: String { preferred.model ?? preferred.name }
    public var availableProtocols: [ScannerProtocolKind] { devices.map(\.protocolKind) }

    public init(physicalKey: String, devices: [ScannerDevice]) {
        precondition(!devices.isEmpty, "Una voce deve avere almeno un dispositivo")
        self.physicalKey = physicalKey
        self.devices = devices.sorted { lhs, rhs in
            lhs.protocolKind == rhs.protocolKind ? lhs.id.rawValue < rhs.id.rawValue : lhs.protocolKind < rhs.protocolKind
        }
    }
}

/// Scoperta unificata: ascolta tutti i motori e produce un solo elenco, una voce per dispositivo fisico.
/// La scelta del motore segue la priorità eSCL → Brother → ImageCaptureCore.
public actor UnifiedDiscovery {
    private let engines: [any ScanEngine]
    private var devices: [ScannerID: ScannerDevice] = [:]
    private var continuations: [UUID: AsyncStream<[ScannerEntry]>.Continuation] = [:]
    private var listeners: [Task<Void, Never>] = []

    public init(engines: [any ScanEngine]) {
        self.engines = engines
    }

    /// Elenco corrente.
    public var entries: [ScannerEntry] { Self.merge(Array(devices.values)) }

    /// Flusso di elenchi aggiornati. Il primo valore è lo stato attuale. Avvia la scoperta se serve.
    public func updates() -> AsyncStream<[ScannerEntry]> {
        let (stream, continuation) = AsyncStream.makeStream(of: [ScannerEntry].self, bufferingPolicy: .bufferingNewest(1))
        let token = UUID()
        continuations[token] = continuation
        continuation.yield(entries)
        continuation.onTermination = { [weak self] _ in
            Task { await self?.removeContinuation(token) }
        }
        startIfNeeded()
        return stream
    }

    /// Ferma l'ascolto dei motori e chiude i flussi.
    public func stop() {
        listeners.forEach { $0.cancel() }
        listeners.removeAll()
        continuations.values.forEach { $0.finish() }
        continuations.removeAll()
    }

    /// Motore da usare per un dispositivo.
    public func engine(for device: ScannerDevice) -> (any ScanEngine)? {
        engines.first { $0.kind == device.protocolKind }
    }

    /// Motore e dispositivo preferiti per una voce.
    public func route(for entry: ScannerEntry) throws(ScanError) -> (engine: any ScanEngine, device: ScannerDevice) {
        for device in entry.devices {
            if let engine = engine(for: device) { return (engine, device) }
        }
        throw .noEngineAvailable
    }

    /// Unisce i dispositivi in voci: stesso `physicalKey` OPPURE almeno un alias in comune, in modo
    /// transitivo. Ordine alfabetico per nome.
    public static func merge(_ devices: [ScannerDevice]) -> [ScannerEntry] {
        var parent = Array(0..<devices.count)
        func find(_ index: Int) -> Int {
            var root = index
            while parent[root] != root { root = parent[root] }
            var current = index
            while parent[current] != root {
                let next = parent[current]
                parent[current] = root
                current = next
            }
            return root
        }
        func union(_ lhs: Int, _ rhs: Int) {
            let a = find(lhs), b = find(rhs)
            if a != b { parent[max(a, b)] = min(a, b) }
        }
        var owners: [String: Int] = [:]
        for (index, device) in devices.enumerated() {
            for token in ["key:" + device.physicalKey] + device.aliases.sorted() {
                if let owner = owners[token] { union(owner, index) } else { owners[token] = index }
            }
        }
        var groups: [Int: [ScannerDevice]] = [:]
        for (index, device) in devices.enumerated() { groups[find(index), default: []].append(device) }
        return groups.values
            .map { group in
                let entry = ScannerEntry(physicalKey: "", devices: group)
                return ScannerEntry(physicalKey: entry.preferred.physicalKey, devices: group)
            }
            .sorted { lhs, rhs in
                let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                return order == .orderedSame ? lhs.physicalKey < rhs.physicalKey : order == .orderedAscending
            }
    }

    // MARK: - Ripiego automatico

    /// Capacità del primo dispositivo della voce che risponde, provando in ordine di priorità.
    public func capabilities(
        for entry: ScannerEntry
    ) async throws(ScanError) -> (device: ScannerDevice, capabilities: ScannerCapabilities) {
        var firstError: ScanError?
        for device in entry.devices {
            guard let engine = engine(for: device) else {
                firstError = firstError ?? .noEngineAvailable
                continue
            }
            do {
                return (device, try await engine.capabilities(of: device))
            } catch {
                firstError = firstError ?? error
                if !Self.isFallbackEligible(error) { throw error }
            }
        }
        throw firstError ?? .noEngineAvailable
    }

    /// Vero per gli errori di collegamento o di protocollo, per cui ha senso provare un altro modo di
    /// collegarsi. Falso per gli errori che dipendono dallo scanner o dall'utente (occupato, carta, annullamento).
    public static func isFallbackEligible(_ error: ScanError) -> Bool {
        switch error {
        case .unreachable, .timeout, .protocolViolation, .unsupportedSetting,
             .deviceNotFound, .noEngineAvailable, .io:
            true
        case .busy, .feederEmpty, .paperJam, .coverOpen, .cancelled:
            false
        }
    }

    /// Scansiona provando i dispositivi della voce in ordine. Si passa al successivo solo se non è ancora
    /// uscita nessuna pagina e l'errore è di collegamento o di protocollo. Se tutti falliscono,
    /// l'errore è quello del primo tentativo.
    public nonisolated func scan(_ entry: ScannerEntry, settings: ScanSettings) -> AsyncThrowingStream<ScanEvent, any Error> {
        let engines = self.engines
        return AsyncThrowingStream { continuation in
            let task = Task {
                await Self.runWithFallback(entry, settings: settings, engines: engines, continuation: continuation)
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func runWithFallback(
        _ entry: ScannerEntry,
        settings: ScanSettings,
        engines: [any ScanEngine],
        continuation: AsyncThrowingStream<ScanEvent, any Error>.Continuation
    ) async {
        var firstError: ScanError?
        let devices = entry.devices
        for (index, device) in devices.enumerated() {
            if Task.isCancelled {
                continuation.finish(throwing: ScanError.cancelled)
                return
            }
            var pageEmitted = false
            var failure: ScanError
            do {
                guard let engine = engines.first(where: { $0.kind == device.protocolKind }) else {
                    throw ScanError.noEngineAvailable
                }
                let capabilities = try await engine.capabilities(of: device)
                let adapted = settings.adapted(to: capabilities)
                for try await event in engine.scan(device, settings: adapted) {
                    if case .page = event { pageEmitted = true }
                    continuation.yield(event)
                }
                if Task.isCancelled {
                    continuation.finish(throwing: ScanError.cancelled)
                } else {
                    continuation.finish()
                }
                return
            } catch let error as ScanError {
                failure = error
            } catch is CancellationError {
                failure = .cancelled
            } catch {
                failure = .io(String(describing: error))
            }
            if Task.isCancelled { failure = .cancelled }
            firstError = firstError ?? failure
            let next = index + 1
            guard !pageEmitted, isFallbackEligible(failure), next < devices.count else {
                // Dopo una pagina o per errori non di collegamento si riporta l'errore vero;
                // finiti i dispositivi, quello del primo tentativo.
                let final = (pageEmitted || !isFallbackEligible(failure)) ? failure : (firstError ?? failure)
                continuation.finish(throwing: final)
                return
            }
            let from = label(device, among: devices)
            let to = label(devices[next], among: devices)
            continuation.yield(.progress(
                fraction: nil,
                message: "Collegamento con \(from) non riuscito, riprovo con \(to)…"
            ))
        }
        continuation.finish(throwing: firstError ?? ScanError.noEngineAvailable)
    }

    /// Nome del modo di collegarsi; per due dispositivi dello stesso motore distingue HTTP e HTTPS.
    private static func label(_ device: ScannerDevice, among devices: [ScannerDevice]) -> String {
        let name = device.protocolKind.displayName
        guard devices.filter({ $0.protocolKind == device.protocolKind }).count > 1,
              case let .network(_, _, useTLS, _) = device.endpoint else { return name }
        return name + (useTLS ? " in HTTPS" : " in HTTP")
    }

    // MARK: - Interni

    private func startIfNeeded() {
        guard listeners.isEmpty else { return }
        for engine in engines {
            let task = Task { [weak self] in
                for await event in engine.discoveryEvents() {
                    guard let self else { return }
                    await self.apply(event)
                }
            }
            listeners.append(task)
        }
    }

    func apply(_ event: DiscoveryEvent) {
        switch event {
        case let .appeared(device): devices[device.id] = device
        case let .disappeared(id): devices[id] = nil
        }
        let snapshot = entries
        continuations.values.forEach { $0.yield(snapshot) }
    }

    private func removeContinuation(_ token: UUID) {
        continuations[token] = nil
    }
}
