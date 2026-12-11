import Foundation
import Testing
@testable import MascaScanCore

@Suite("Scoperta eSCL")
struct ESCLDiscoveryTests {
    @Test("TXT completo: modello, percorso senza barre, hint e alias")
    func txtCompleto() {
        let device = ESCLDiscovery.device(
            serviceName: "HP  Envy 6400", serviceType: "_uscan._tcp.", host: "ENVY.local.", port: 8080,
            txt: ["ty": "HP ENVY 6400", "rs": "/eSCL/", "is": "platen, adf", "UUID": "ABC-123"]
        )
        #expect(device.id == ScannerID("escl:http:HP  Envy 6400"))
        #expect(device.model == "HP ENVY 6400")
        #expect(device.protocolKind == .escl)
        #expect(device.endpoint == .network(host: "ENVY.local.", port: 8080, useTLS: false, resourcePath: "eSCL"))
        #expect(device.physicalKey == "envy")
        #expect(device.aliases == ["name:hp envy 6400", "uuid:abc-123"])
        #expect(device.hints.flatbed == true)
        #expect(device.hints.feeder == true)
    }

    @Test("HTTPS: porta 0 diventa 443, rs assente diventa eSCL")
    func httpsPortaZero() {
        let device = ESCLDiscovery.device(serviceName: "X", serviceType: "_uscans._tcp", host: "x.local", port: 0, txt: [:])
        #expect(device.id == ScannerID("escl:https:X"))
        #expect(device.endpoint == .network(host: "x.local", port: 443, useTLS: true, resourcePath: "eSCL"))
        #expect(device.aliases == ["name:x"])
        #expect(device.hints == SourceHints())
    }

    @Test("HTTP: porta 0 diventa 80, rs vuoto e chiavi in maiuscolo")
    func httpPortaZero() {
        let device = ESCLDiscovery.device(
            serviceName: "X", serviceType: "_uscan._tcp", host: "x.local", port: 0,
            txt: ["RS": "", "TY": "Modello", "IS": "feeder"]
        )
        #expect(device.endpoint == .network(host: "x.local", port: 80, useTLS: false, resourcePath: "eSCL"))
        #expect(device.model == "Modello")
        #expect(device.hints.feeder == true)
        #expect(device.hints.flatbed == nil)
    }

    @Test("Percorso personalizzato con barre multiple")
    func percorsoPersonalizzato() {
        let device = ESCLDiscovery.device(
            serviceName: "X", serviceType: "_uscan._tcp", host: "x.local", port: 80, txt: ["rs": "//scan/v1//"]
        )
        #expect(device.endpoint == .network(host: "x.local", port: 80, useTLS: false, resourcePath: "scan/v1"))
    }

    @Test("_uscan e _uscans dello stesso host sono una voce, HTTP preferito")
    func httpEHttpsUnaVoce() {
        let https = ESCLDiscovery.device(serviceName: "Envy", serviceType: "_uscans._tcp", host: "envy.local", port: 443, txt: [:])
        let http = ESCLDiscovery.device(serviceName: "Envy", serviceType: "_uscan._tcp", host: "envy.local", port: 80, txt: [:])
        let entries = UnifiedDiscovery.merge([https, http])
        #expect(entries.count == 1)
        #expect(entries[0].preferred.id == http.id)
        #expect(entries[0].devices.map(\.id) == [http.id, https.id])
        #expect(entries[0].physicalKey == "envy")
    }

    @Test("eSCL più ImageCapture con solo alias nome: una voce con eSCL preferito")
    func esclPiuImageCapturePerNome() {
        let escl = ESCLDiscovery.device(serviceName: "HP Envy", serviceType: "_uscan._tcp", host: "envy.local", port: 80, txt: [:])
        let ica = ScannerDevice(
            id: ScannerID("ica:1"), name: "hp  ENVY ", protocolKind: .imageCapture,
            endpoint: .local(identifier: "ica-1"), aliases: [ScannerDevice.nameAlias("hp  ENVY ")]
        )
        let entries = UnifiedDiscovery.merge([ica, escl])
        #expect(entries.count == 1)
        #expect(entries[0].preferred.protocolKind == .escl)
        #expect(entries[0].physicalKey == "envy")
        #expect(entries[0].availableProtocols == [.escl, .imageCapture])
    }

    @Test("eSCL più ImageCapture con alias UUID")
    func esclPiuImageCapturePerUUID() {
        let escl = ESCLDiscovery.device(
            serviceName: "Scanner A", serviceType: "_uscan._tcp", host: "a.local", port: 80, txt: ["uuid": "ABCD"]
        )
        let ica = ScannerDevice(
            id: ScannerID("ica:2"), name: "Altro nome", protocolKind: .imageCapture,
            endpoint: .local(identifier: "ica-2"), aliases: [ScannerDevice.uuidAlias("abcd")]
        )
        #expect(UnifiedDiscovery.merge([escl, ica]).count == 1)
    }

    @Test("Unione transitiva: A-B per host, B-C per alias")
    func unioneTransitiva() {
        let a = ScannerDevice(id: ScannerID("a"), name: "A", protocolKind: .escl,
                              endpoint: .network(host: "h.local", port: 80, useTLS: false, resourcePath: nil))
        let b = ScannerDevice(id: ScannerID("b"), name: "B", protocolKind: .brother,
                              endpoint: .network(host: "h.local", port: 54921, useTLS: false, resourcePath: nil),
                              aliases: ["uuid:1"])
        let c = ScannerDevice(id: ScannerID("c"), name: "C", protocolKind: .imageCapture,
                              endpoint: .local(identifier: "c"), aliases: ["uuid:1"])
        let entries = UnifiedDiscovery.merge([c, a, b])
        #expect(entries.count == 1)
        #expect(entries[0].devices.count == 3)
        #expect(entries[0].physicalKey == "h")
    }

    @Test("Due scanner diversi restano due voci")
    func dueScannerDiversi() {
        let a = ESCLDiscovery.device(serviceName: "Uno", serviceType: "_uscan._tcp", host: "uno.local", port: 80, txt: ["uuid": "1"])
        let b = ESCLDiscovery.device(serviceName: "Due", serviceType: "_uscan._tcp", host: "due.local", port: 80, txt: ["uuid": "2"])
        #expect(UnifiedDiscovery.merge([a, b]).count == 2)
    }
}
