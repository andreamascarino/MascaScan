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
