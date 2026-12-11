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

    /// Unisce i dispositivi in voci, raggruppando per `physicalKey`. Ordine alfabetico per nome.
    public static func merge(_ devices: [ScannerDevice]) -> [ScannerEntry] {
        Dictionary(grouping: devices, by: \.physicalKey)
            .map { ScannerEntry(physicalKey: $0.key, devices: $0.value) }
            .sorted { lhs, rhs in
                let order = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
                return order == .orderedSame ? lhs.physicalKey < rhs.physicalKey : order == .orderedAscending
            }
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
