import Foundation
import Testing
@testable import MascaScanCore

@Suite("Motore finto")
struct MockEngineTests {
    let engine = MockScanEngine.demo(stepDelay: .zero)
    var mfc: ScannerDevice { engine.devices[0] }
    var flatbedOnly: ScannerDevice { engine.devices[1] }

    @Test("Piano: una pagina A4 alla risoluzione limitata")
    func flatbedSinglePage() async throws {
        let settings = ScanSettings(source: .flatbed, colorMode: .color, resolution: 300, paperSize: .a4)
        let pages = try await engine.scanAllPages(mfc, settings: settings)
        #expect(pages.count == 1)
        guard case let .raw(image) = pages[0].image else {
            Issue.record("Attesa immagine raw")
            return
        }
        #expect(pages[0].resolution == 150)
        #expect(image.width == PaperSize.a4.pixels(atDPI: 150).width)
        #expect(image.layout == .rgb8)
    }

    @Test("ADF: più pagine in ordine")
    func feederMultiplePages() async throws {
        let settings = ScanSettings(source: .feeder, colorMode: .grayscale, resolution: 100)
        let pages = try await engine.scanAllPages(mfc, settings: settings)
        #expect(pages.map(\.index) == [0, 1, 2])
        if case let .raw(image) = pages[0].image {
            #expect(image.layout == .gray8)
        }
    }

    @Test("Sorgente non supportata: errore tipizzato")
    func unsupportedSource() async {
        await #expect(throws: ScanError.unsupportedSetting("sorgente Alimentatore (ADF)")) {
            _ = try await engine.scanAllPages(flatbedOnly, settings: ScanSettings(source: .feeder))
        }
    }

    @Test("Errore iniettato arriva al chiamante")
    func injectedFailure() async {
        let failing = MockScanEngine(devices: engine.devices, failure: .paperJam)
        await #expect(throws: ScanError.paperJam) {
            _ = try await failing.scanAllPages(failing.devices[0], settings: ScanSettings(source: .flatbed, resolution: 100))
        }
    }

    @Test("L'avanzamento arriva fino a 1")
    func progressReachesOne() async throws {
        let box = ProgressBox()
        _ = try await engine.scanAllPages(mfc, settings: ScanSettings(resolution: 100)) { fraction, _ in
            box.append(fraction)
        }
        #expect(box.values.last == 1)
    }

    @Test("Bianco e nero produce solo 0 e 255")
    func blackAndWhitePixels() throws {
        let image = try TestPattern.make(paper: .a5, dpi: 50, colorMode: .blackAndWhite, pageNumber: 1)
        #expect(Set(image.pixels).isSubset(of: [0, 255]))
    }
}

private final class ProgressBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [Double?] = []
    func append(_ value: Double?) { lock.lock(); storage.append(value); lock.unlock() }
    var values: [Double?] { lock.lock(); defer { lock.unlock() }; return storage }
}
