import Foundation
import Testing
@testable import MascaScanCore

@Suite("Modelli")
struct ModelsTests {
    @Test("La chiave fisica ignora maiuscole, punto finale e .local")
    func physicalKeyNormalization() {
        #expect(ScannerDevice.normalizeKey("BRN30055C4D3DCF.local.") == "brn30055c4d3dcf")
        #expect(ScannerDevice.normalizeKey(" Scanner.LOCAL ") == "scanner")
        let device = ScannerDevice(
            id: ScannerID("a"), name: "Brother", protocolKind: .brother,
            endpoint: .network(host: "BRN30055C4D3DCF.local.", port: 54921, useTLS: false, resourcePath: nil)
        )
        #expect(device.physicalKey == "brn30055c4d3dcf")
    }

    @Test("Priorità dei motori: eSCL, Brother, ImageCaptureCore")
    func protocolPriority() {
        #expect(ScannerProtocolKind.allCases.sorted() == [.escl, .brother, .imageCapture])
    }

    @Test("A4 a 300 DPI è 2480×3508 pixel")
    func paperPixels() {
        let size = PaperSize.a4.pixels(atDPI: 300)
        #expect(size.width == 2480)
        #expect(size.height == 3508)
    }

    @Test("Le impostazioni si adattano alle capacità dello scanner")
    func settingsAdaptation() {
        let caps = ScannerCapabilities(sources: [.flatbed], colorModes: [.grayscale], resolutions: [150, 300, 600], flatbedPaperSizes: [.a4])
        let input = ScanSettings(source: .feeder, colorMode: .color, resolution: 400, paperSize: .legal)
        let adapted = input.adapted(to: caps)
        #expect(adapted.source == .flatbed)
        #expect(adapted.colorMode == .grayscale)
        #expect(adapted.resolution == 300)
        #expect(adapted.paperSize == .a4)
    }

    @Test("A parità di distanza si sceglie la risoluzione più alta")
    func resolutionTieBreak() {
        let caps = ScannerCapabilities(sources: [.flatbed], resolutions: [200, 400])
        #expect(ScanSettings(resolution: 300).adapted(to: caps).resolution == 400)
    }

    @Test("La qualità JPEG resta tra 0 e 1")
    func jpegQualityClamp() {
        #expect(ScanSettings(jpegQuality: 3).jpegQuality == 1)
        #expect(ScanSettings(jpegQuality: -1).jpegQuality == 0)
    }

    @Test("RawImage rifiuta dati insufficienti")
    func rawImageValidation() throws {
        #expect(throws: ScanError.self) {
            _ = try RawImage(width: 10, height: 10, layout: .rgb8, pixels: Data(count: 299))
        }
        let ok = try RawImage(width: 10, height: 10, layout: .rgb8, pixels: Data(count: 300))
        #expect(ok.bytesPerRow == 30)
    }

    @Test("Gli errori hanno un messaggio in italiano")
    func errorMessages() {
        #expect(ScanError.feederEmpty.localizedDescription == "Non ci sono fogli nell'alimentatore.")
        #expect(ScanError.timeout.errorDescription?.isEmpty == false)
    }
}
