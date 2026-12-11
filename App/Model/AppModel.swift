import AppKit
import MascaScanCore
import Observation
import UniformTypeIdentifiers

/// Stato dell'interfaccia: elenco scanner, impostazioni, pagine acquisite, salvataggio.
@MainActor
@Observable
final class AppModel {
    // Scoperta
    private(set) var entries: [ScannerEntry] = []
    var selectedEntryID: ScannerEntry.ID? {
        didSet { if oldValue != selectedEntryID { Task { await loadCapabilities() } } }
    }
    private(set) var capabilities: ScannerCapabilities?

    // Impostazioni e risultato
    var settings = ScanSettings.default
    private(set) var pages: [ScannedPage] = []
    private(set) var previews: [ScannedPage.ID: CGImage] = [:]
    var selectedPageID: ScannedPage.ID?

    // Stato
    private(set) var isScanning = false
    private(set) var progress: Double?
    private(set) var statusMessage = "Ricerca scanner in corso…"
    var errorMessage: String?

    private let discovery: UnifiedDiscovery
    private var scanTask: Task<Void, Never>?

    init(engines: [any ScanEngine] = AppModel.defaultEngines()) {
        discovery = UnifiedDiscovery(engines: engines)
    }

    /// Per ora solo il motore finto. I motori veri si aggiungono qui, in ordine di priorità.
    static func defaultEngines() -> [any ScanEngine] {
        [MockScanEngine.demo()]
    }

    var selectedEntry: ScannerEntry? { entries.first { $0.id == selectedEntryID } }
    var canScan: Bool { selectedEntry != nil && !isScanning }
    var canSave: Bool { !pages.isEmpty && !isScanning }

    func start() async {
        for await snapshot in await discovery.updates() {
            entries = snapshot
            if selectedEntryID == nil || !snapshot.contains(where: { $0.id == selectedEntryID }) {
                selectedEntryID = snapshot.first?.id
            }
            statusMessage = snapshot.isEmpty ? "Ricerca scanner in corso…" : "\(snapshot.count) scanner trovati"
        }
    }

    private func loadCapabilities() async {
        capabilities = nil
        guard let entry = selectedEntry else { return }
        do {
            let route = try await discovery.route(for: entry)
            let caps = try await route.engine.capabilities(of: route.device)
            capabilities = caps
            settings = settings.adapted(to: caps)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func scan() {
        guard let entry = selectedEntry, !isScanning else { return }
        isScanning = true
        progress = 0
        errorMessage = nil
        pages = []
        previews = [:]
        let requested = settings
        scanTask = Task {
            defer {
                isScanning = false
                progress = nil
            }
            do {
                let route = try await discovery.route(for: entry)
                let effective = capabilities.map { requested.adapted(to: $0) } ?? requested
                for try await event in route.engine.scan(route.device, settings: effective) {
                    switch event {
                    case let .progress(fraction, message):
                        progress = fraction
                        statusMessage = message
                    case let .page(page):
                        pages.append(page)
                        previews[page.id] = try? PageExporter.cgImage(from: page)
                        selectedPageID = page.id
                    case let .finished(count):
                        statusMessage = count == 1 ? "1 pagina acquisita" : "\(count) pagine acquisite"
                    }
                }
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = "Scansione non riuscita"
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    func save() {
        guard canSave else { return }
        let panel = NSSavePanel()
        panel.title = "Salva scansione"
        panel.prompt = "Salva"
        panel.canCreateDirectories = true
        panel.allowedContentTypes = [settings.outputFormat == .pdf ? .pdf : .jpeg]
        panel.nameFieldStringValue = "Scansione \(Self.fileDate()).\(settings.outputFormat.fileExtension)"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let written = try PageExporter.write(pages, settings: settings, to: url)
            statusMessage = written.count == 1 ? "Salvato \(written[0].lastPathComponent)" : "Salvati \(written.count) file"
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private static func fileDate() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }
}
