import Foundation
import Testing
@testable import MascaScanCore

private func device(_ id: String, host: String, kind: ScannerProtocolKind, name: String = "Scanner") -> ScannerDevice {
    ScannerDevice(
        id: ScannerID(id), name: name, protocolKind: kind,
        endpoint: .network(host: host, port: 80, useTLS: false, resourcePath: nil)
    )
}

@Suite("Scoperta unificata")
struct DiscoveryTests {
    @Test("Stesso dispositivo da due motori: una voce, eSCL preferito")
    func mergePrefersESCL() {
        let brother = device("b", host: "mfc.local.", kind: .brother)
        let escl = device("e", host: "MFC.local", kind: .escl)
        let entries = UnifiedDiscovery.merge([brother, escl])
        #expect(entries.count == 1)
        #expect(entries[0].preferred.protocolKind == .escl)
        #expect(entries[0].availableProtocols == [.escl, .brother])
    }

    @Test("Dispositivi diversi restano separati e ordinati per nome")
    func mergeKeepsDistinct() {
        let entries = UnifiedDiscovery.merge([
            device("z", host: "z.local", kind: .brother, name: "Zeta"),
            device("a", host: "a.local", kind: .imageCapture, name: "alfa"),
        ])
        #expect(entries.map(\.displayName) == ["alfa", "Zeta"])
    }

    @Test("Il flusso unisce più motori e instrada al motore preferito")
    func streamMergesEngines() async throws {
        let brother = MockScanEngine(kind: .brother, devices: [device("b", host: "mfc.local", kind: .brother)])
        let escl = MockScanEngine(kind: .escl, devices: [device("e", host: "mfc.local", kind: .escl)])
        let discovery = UnifiedDiscovery(engines: [brother, escl])

        var last: [ScannerEntry] = []
        for await snapshot in await discovery.updates() {
            last = snapshot
            if snapshot.first?.devices.count == 2 { break }
        }
        #expect(last.count == 1)
        let route = try await discovery.route(for: last[0])
        #expect(route.engine.kind == .escl)
        #expect(route.device.id == ScannerID("e"))
        await discovery.stop()
    }

    @Test("Un dispositivo che scompare esce dall'elenco")
    func disappearRemoves() async {
        let discovery = UnifiedDiscovery(engines: [])
        await discovery.apply(.appeared(device("x", host: "x.local", kind: .brother)))
        #expect(await discovery.entries.count == 1)
        await discovery.apply(.disappeared(ScannerID("x")))
        #expect(await discovery.entries.isEmpty)
    }

    @Test("Senza motore adatto l'instradamento fallisce con errore tipizzato")
    func routeWithoutEngine() async {
        let discovery = UnifiedDiscovery(engines: [])
        let entry = ScannerEntry(physicalKey: "x", devices: [device("x", host: "x.local", kind: .imageCapture)])
        await #expect(throws: ScanError.noEngineAvailable) {
            try await discovery.route(for: entry)
        }
    }
}

// MARK: - Ripiego automatico

/// Motore finto con esito deciso per dispositivo: eventi da emettere e poi un errore opzionale.
private struct ScriptedEngine: ScanEngine {
    struct Script: Sendable {
        var capabilitiesError: ScanError?
        var pages: Int = 0
        var error: ScanError?
        var hangs = false
    }
    let kind: ScannerProtocolKind
    let scripts: [ScannerID: Script]
    let log: AttemptLog

    func discoveryEvents() -> AsyncStream<DiscoveryEvent> { AsyncStream { $0.finish() } }

    func capabilities(of device: ScannerDevice) async throws(ScanError) -> ScannerCapabilities {
        if let error = scripts[device.id]?.capabilitiesError { throw error }
        return ScannerCapabilities(sources: [.flatbed])
    }

    func scan(_ device: ScannerDevice, settings: ScanSettings) -> AsyncThrowingStream<ScanEvent, any Error> {
        let script = scripts[device.id] ?? Script()
        let log = self.log
        return AsyncThrowingStream { continuation in
            let task = Task {
                await log.record(device.id.rawValue)
                for index in 0..<script.pages {
                    let image = try! TestPattern.make(paper: .a5, dpi: 20, colorMode: .grayscale, pageNumber: 1)
                    continuation.yield(.page(ScannedPage(index: index, image: .raw(image), resolution: 20)))
                }
                if script.hangs {
                    while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
                    await log.recordCancelled()
                    continuation.finish(throwing: CancellationError())
                    return
                }
                if let error = script.error { continuation.finish(throwing: error) } else {
                    continuation.yield(.finished(pageCount: script.pages))
                    continuation.finish()
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

private actor AttemptLog {
    private(set) var attempts: [String] = []
    private(set) var cancelled = false
    func record(_ id: String) { attempts.append(id) }
    func recordCancelled() { cancelled = true }
}

private struct Collected {
    var events: [ScanEvent] = []
    var error: ScanError?
    var messages: [String] {
        events.compactMap { if case let .progress(_, message) = $0 { message } else { nil } }
    }
    var pageCount: Int { events.filter { if case .page = $0 { true } else { false } }.count }
}

private func collect(_ stream: AsyncThrowingStream<ScanEvent, any Error>) async -> Collected {
    var result = Collected()
    do {
        for try await event in stream { result.events.append(event) }
    } catch {
        result.error = error as? ScanError
    }
    return result
}

private let httpDevice = ESCLDiscovery.device(serviceName: "Envy", serviceType: "_uscan._tcp", host: "envy.local", port: 80, txt: [:])
private let httpsDevice = ESCLDiscovery.device(serviceName: "Envy", serviceType: "_uscans._tcp", host: "envy.local", port: 443, txt: [:])
private let brotherDevice = ScannerDevice(
    id: ScannerID("brother:envy"), name: "Envy", protocolKind: .brother,
    endpoint: .network(host: "envy.local", port: 54921, useTLS: false, resourcePath: nil)
)

private func fallbackSetup(
    _ scripts: [ScannerID: ScriptedEngine.Script]
) -> (UnifiedDiscovery, ScannerEntry, AttemptLog) {
    let log = AttemptLog()
    let discovery = UnifiedDiscovery(engines: [
        ScriptedEngine(kind: .escl, scripts: scripts, log: log),
        ScriptedEngine(kind: .brother, scripts: scripts, log: log),
    ])
    let entry = ScannerEntry(physicalKey: "envy", devices: [httpsDevice, httpDevice, brotherDevice])
    return (discovery, entry, log)
}

@Suite("Ripiego automatico tra motori")
struct FallbackTests {
    @Test("Errore di collegamento: passa al successivo con messaggio di avanzamento")
    func ripiegoSuErroreDiCollegamento() async {
        let (discovery, entry, log) = fallbackSetup([
            httpDevice.id: .init(error: .unreachable("rifiutata")),
            httpsDevice.id: .init(pages: 1),
        ])
        let result = await collect(discovery.scan(entry, settings: .default))
        #expect(result.error == nil)
        #expect(result.pageCount == 1)
        #expect(result.messages == ["Collegamento con eSCL / AirScan in HTTP non riuscito, riprovo con eSCL / AirScan in HTTPS…"])
        #expect(await log.attempts == [httpDevice.id.rawValue, httpsDevice.id.rawValue])
    }

    @Test("Errore nelle capacità: ripiega sul dispositivo dopo")
    func ripiegoSuCapacita() async {
        let (discovery, entry, _) = fallbackSetup([
            httpDevice.id: .init(capabilitiesError: .timeout),
            httpsDevice.id: .init(capabilitiesError: .timeout),
            brotherDevice.id: .init(pages: 2),
        ])
        let result = await collect(discovery.scan(entry, settings: .default))
        #expect(result.error == nil)
        #expect(result.pageCount == 2)
        #expect(result.messages.last == "Collegamento con eSCL / AirScan in HTTPS non riuscito, riprovo con Brother (rete)…")
    }

    @Test("Nessun ripiego dopo una pagina")
    func nessunRipiegoDopoUnaPagina() async {
        let (discovery, entry, log) = fallbackSetup([
            httpDevice.id: .init(pages: 1, error: .io("disco")),
            httpsDevice.id: .init(pages: 1),
        ])
        let result = await collect(discovery.scan(entry, settings: .default))
        #expect(result.error == .io("disco"))
        #expect(result.pageCount == 1)
        #expect(await log.attempts == [httpDevice.id.rawValue])
    }

    @Test("Nessun ripiego per alimentatore vuoto e per scanner occupato")
    func nessunRipiegoPerErroriDelloScanner() async {
        for error in [ScanError.feederEmpty, .busy, .paperJam, .coverOpen] {
            let (discovery, entry, log) = fallbackSetup([
                httpDevice.id: .init(error: error),
                httpsDevice.id: .init(pages: 1),
            ])
            let result = await collect(discovery.scan(entry, settings: .default))
            #expect(result.error == error)
            #expect(result.messages.isEmpty)
            #expect(await log.attempts == [httpDevice.id.rawValue])
        }
    }

    @Test("Tutti falliti: errore del primo tentativo")
    func tuttiFalliti() async {
        let (discovery, entry, log) = fallbackSetup([
            httpDevice.id: .init(error: .unreachable("primo")),
            httpsDevice.id: .init(error: .timeout),
            brotherDevice.id: .init(error: .protocolViolation("terzo")),
        ])
        let result = await collect(discovery.scan(entry, settings: .default))
        #expect(result.error == .unreachable("primo"))
        #expect(result.messages.count == 2)
        #expect(await log.attempts.count == 3)
    }

    @Test("Voce senza motore adatto: errore noEngineAvailable")
    func senzaMotore() async {
        let discovery = UnifiedDiscovery(engines: [])
        let entry = ScannerEntry(physicalKey: "envy", devices: [httpDevice])
        let result = await collect(discovery.scan(entry, settings: .default))
        #expect(result.error == .noEngineAvailable)
    }

    @Test("Annullamento: ferma la scansione in corso e non ripiega")
    func annullamento() async {
        let (discovery, entry, log) = fallbackSetup([
            httpDevice.id: .init(hangs: true),
            httpsDevice.id: .init(pages: 1),
        ])
        let consumer = Task { await collect(discovery.scan(entry, settings: .default)) }
        while await log.attempts.isEmpty { try? await Task.sleep(for: .milliseconds(5)) }
        consumer.cancel()
        _ = await consumer.value
        for _ in 0..<200 where !(await log.cancelled) { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(await log.cancelled)
        #expect(await log.attempts == [httpDevice.id.rawValue])
    }

    @Test("capabilities(for:) restituisce il primo dispositivo che risponde")
    func capacitaConRipiego() async throws {
        let (discovery, entry, _) = fallbackSetup([
            httpDevice.id: .init(capabilitiesError: .unreachable("x")),
        ])
        let result = try await discovery.capabilities(for: entry)
        #expect(result.device.id == httpsDevice.id)
    }

    @Test("capabilities(for:) con tutti falliti lancia l'errore del primo")
    func capacitaTuttiFalliti() async {
        let (discovery, entry, _) = fallbackSetup([
            httpDevice.id: .init(capabilitiesError: .unreachable("primo")),
            httpsDevice.id: .init(capabilitiesError: .timeout),
            brotherDevice.id: .init(capabilitiesError: .timeout),
        ])
        await #expect(throws: ScanError.unreachable("primo")) {
            try await discovery.capabilities(for: entry)
        }
    }

    @Test("Idoneità al ripiego")
    func idoneita() {
        #expect(UnifiedDiscovery.isFallbackEligible(.timeout))
        #expect(UnifiedDiscovery.isFallbackEligible(.io("x")))
        #expect(!UnifiedDiscovery.isFallbackEligible(.busy))
        #expect(!UnifiedDiscovery.isFallbackEligible(.cancelled))
    }
}
