import Foundation

/// Motore finto per sviluppo, anteprime SwiftUI e test. Nessuna rete.
public struct MockScanEngine: ScanEngine {
    public let kind: ScannerProtocolKind
    public let devices: [ScannerDevice]
    public let capabilitiesByDevice: [ScannerID: ScannerCapabilities]
    /// Pagine prodotte con l'alimentatore.
    public let feederPageCount: Int
    /// Se impostato, la scansione fallisce con questo errore dopo l'avvio.
    public let failure: ScanError?
    /// Pausa tra un passo e l'altro, per vedere l'avanzamento nell'interfaccia.
    public let stepDelay: Duration
    /// Limite di DPI usato per generare le immagini (le immagini vere a 600 DPI sono enormi).
    public let maxGeneratedDPI: Int

    public init(
        kind: ScannerProtocolKind = .brother,
        devices: [ScannerDevice],
        capabilitiesByDevice: [ScannerID: ScannerCapabilities] = [:],
        feederPageCount: Int = 3,
        failure: ScanError? = nil,
        stepDelay: Duration = .zero,
        maxGeneratedDPI: Int = 150
    ) {
        self.kind = kind
        self.devices = devices
        self.capabilitiesByDevice = capabilitiesByDevice
        self.feederPageCount = feederPageCount
        self.failure = failure
        self.stepDelay = stepDelay
        self.maxGeneratedDPI = maxGeneratedDPI
    }

    /// Configurazione dimostrativa: un multifunzione con piano e ADF e uno scanner solo piano.
    public static func demo(stepDelay: Duration = .milliseconds(300)) -> MockScanEngine {
        let mfc = ScannerDevice(
            id: ScannerID("mock-mfc"),
            name: "BRN-DEMO",
            model: "Multifunzione dimostrativa",
            protocolKind: .brother,
            endpoint: .network(host: "demo-mfc.local", port: 54921, useTLS: false, resourcePath: nil),
            hints: SourceHints(flatbed: true, feeder: true, button: true)
        )
        let flatbed = ScannerDevice(
            id: ScannerID("mock-flatbed"),
            name: "Piano-DEMO",
            model: "Scanner piano dimostrativo",
            protocolKind: .brother,
            endpoint: .network(host: "demo-flatbed.local", port: 54921, useTLS: false, resourcePath: nil),
            hints: SourceHints(flatbed: true, feeder: false)
        )
        return MockScanEngine(
            devices: [mfc, flatbed],
            capabilitiesByDevice: [
                mfc.id: ScannerCapabilities(sources: [.flatbed, .feeder], resolutions: [100, 150, 200, 300, 600], flatbedPaperSizes: [.a4, .a5, .letter]),
                flatbed.id: ScannerCapabilities(sources: [.flatbed], colorModes: [.color, .grayscale], resolutions: [150, 300], flatbedPaperSizes: [.a4, .a5]),
            ],
            feederPageCount: 3,
            stepDelay: stepDelay
        )
    }

    public func discoveryEvents() -> AsyncStream<DiscoveryEvent> {
        AsyncStream { continuation in
            for device in devices { continuation.yield(.appeared(device)) }
            continuation.finish()
        }
    }

    public func capabilities(of device: ScannerDevice) async throws(ScanError) -> ScannerCapabilities {
        guard devices.contains(where: { $0.id == device.id }) else { throw .deviceNotFound(device.name) }
        return capabilitiesByDevice[device.id] ?? ScannerCapabilities(sources: [.flatbed, .feeder])
    }

    public func scan(_ device: ScannerDevice, settings: ScanSettings) -> AsyncThrowingStream<ScanEvent, any Error> {
        let engine = self
        return AsyncThrowingStream { continuation in
            let task = Task {
                do throws(ScanError) {
                    let count = try await engine.performScan(device, settings: settings) { continuation.yield($0) }
                    continuation.yield(.finished(pageCount: count))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private func performScan(
        _ device: ScannerDevice,
        settings: ScanSettings,
        emit: @Sendable (ScanEvent) -> Void
    ) async throws(ScanError) -> Int {
        let caps = try await capabilities(of: device)
        guard caps.sources.contains(settings.source) else {
            throw .unsupportedSetting("sorgente \(settings.source.displayName)")
        }
        let pages = settings.source == .feeder ? feederPageCount : 1
        if settings.source == .feeder, pages == 0 { throw .feederEmpty }
        emit(.progress(fraction: 0, message: "Connessione a \(device.name)…"))
        try await pause()
        if let failure { throw failure }

        let dpi = min(settings.resolution, maxGeneratedDPI)
        for index in 0..<pages {
            try await pause()
            emit(.progress(fraction: Double(index) / Double(pages), message: "Acquisizione pagina \(index + 1) di \(pages)…"))
            let image = try TestPattern.make(paper: settings.paperSize, dpi: dpi, colorMode: settings.colorMode, pageNumber: index + 1)
            emit(.page(ScannedPage(index: index, image: .raw(image), resolution: dpi)))
        }
        emit(.progress(fraction: 1, message: "Completato"))
        return pages
    }

    private func pause() async throws(ScanError) {
        if Task.isCancelled { throw .cancelled }
        guard stepDelay > .zero else { return }
        do { try await Task.sleep(for: stepDelay) } catch { throw .cancelled }
    }
}

/// Generatore di immagini di prova: sfumatura, cornice nera e strisce che indicano il numero di pagina.
public enum TestPattern {
    public static func make(paper: PaperSize, dpi: Int, colorMode: ColorMode, pageNumber: Int) throws(ScanError) -> RawImage {
        let (width, height) = paper.pixels(atDPI: dpi)
        let layout: PixelLayout = colorMode == .color ? .rgb8 : .gray8
        let bpp = layout.bytesPerPixel
        let rowBytes = width * bpp
        var buffer = [UInt8](repeating: 255, count: rowBytes * height)
        let border = max(2, dpi / 25)
        let stripeHeight = max(4, height / 40)
        let stripeTop = border * 3
        let stripeLeft = width / 10
        let stripeRight = width / 3
        for y in 0..<height {
            let green = y * 255 / max(1, height - 1)
            let inStripeRow = isStripeRow(y, top: stripeTop, stripeHeight: stripeHeight, pageNumber: pageNumber)
            let rowStart = y * rowBytes
            for x in 0..<width {
                let inBorder = x < border || y < border || x >= width - border || y >= height - border
                let inStripe = inStripeRow && x > stripeLeft && x < stripeRight
                let dark = inBorder || inStripe
                let red = dark ? 0 : x * 255 / max(1, width - 1)
                let g = dark ? 0 : green
                let blue = dark ? 0 : 200
                let offset = rowStart + x * bpp
                switch colorMode {
                case .color:
                    buffer[offset] = UInt8(red)
                    buffer[offset + 1] = UInt8(g)
                    buffer[offset + 2] = UInt8(blue)
                case .grayscale:
                    buffer[offset] = UInt8(luminance(red, g, blue))
                case .blackAndWhite:
                    buffer[offset] = luminance(red, g, blue) < 128 ? 0 : 255
                }
            }
        }
        return try RawImage(width: width, height: height, layout: layout, pixels: Data(buffer))
    }

    private static func luminance(_ r: Int, _ g: Int, _ b: Int) -> Int {
        (r * 30 + g * 59 + b * 11) / 100
    }

    private static func isStripeRow(_ y: Int, top: Int, stripeHeight: Int, pageNumber: Int) -> Bool {
        guard y >= top else { return false }
        let relative = y - top
        let index = relative / (stripeHeight * 2)
        return index < pageNumber && relative % (stripeHeight * 2) < stripeHeight
    }
}
