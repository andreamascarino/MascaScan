import AppKit
import MascaScanCore
import Observation
import UniformTypeIdentifiers

/// Stato dell'interfaccia: elenco scanner, impostazioni, pagine acquisite, anteprime, salvataggio
/// e modalità diagnostica.
@MainActor
@Observable
final class AppModel {
    // MARK: Scoperta

    private(set) var entries: [ScannerEntry] = []
    /// Voce selezionata. Si cambia solo con `chooseEntry` (scelta dell'utente) o dalla selezione automatica.
    private(set) var selectedEntryID: ScannerEntry.ID?
    private(set) var capabilities: ScannerCapabilities?
    /// Diventa vero se dopo `searchTimeout` non è comparso nessuno scanner: l'interfaccia mostra lo stato vuoto.
    private(set) var searchTimedOut = false

    // MARK: Impostazioni e documento

    var settings: ScanSettings {
        didSet {
            guard settings != oldValue else { return }
            preferences.saveSettings(settings)
            if settings.colorMode != oldValue.colorMode { refreshAllPreviews() }
        }
    }

    /// Pagine del documento corrente, così come le ha consegnate il motore (Brother: sempre a colori).
    private(set) var pages: [ScannedPage] = []
    /// Anteprime già convertite nel modo colore scelto e ridotte per lo schermo.
    private(set) var previews: [ScannedPage.ID: CGImage] = [:]
    var selectedPageID: ScannedPage.ID?

    // MARK: Stato

    private(set) var isScanning = false
    private(set) var isSaving = false
    private(set) var progress: Double?
    private(set) var statusMessage = "Ricerca scanner in corso…"
    var errorMessage: String?
    /// Problema nel preparare l'email dopo un «Salva e invia»: l'avviso offre di mostrare i file nel Finder.
    var mailProblem: String?
    /// File dell'ultimo «Salva e invia», da mostrare nel Finder se l'email non parte.
    private(set) var lastSentFiles: [URL] = []
    private let mailComposer = MailComposer()

    // MARK: Diagnostica

    /// File del registro diagnostico attivo; `nil` = modalità diagnostica spenta.
    private(set) var diagnosticFileURL: URL?
    var isDiagnosticsOn: Bool { diagnosticFileURL != nil }

    // MARK: Interni

    let isDemo: Bool
    private let discovery: UnifiedDiscovery
    private let diagnostics: DiagnosticSession
    private let preferences: ScanPreferences
    private let searchTimeout: Duration
    private var discoveryTask: Task<Void, Never>?
    private var timeoutTask: Task<Void, Never>?
    private var scanTask: Task<Void, Never>?
    /// L'utente ha scelto uno scanner in questa sessione: la selezione automatica non lo cambia più.
    private var userChoseEntry = false
    /// Dopo un salvataggio riuscito la scansione successiva apre un documento nuovo.
    private var nextScanStartsNewDocument = false
    /// Si incrementa a ogni cambio di modo colore, per scartare le anteprime calcolate col modo vecchio.
    private var previewGeneration = 0

    init(
        launch: LaunchOptions = .current,
        preferences: ScanPreferences = ScanPreferences(),
        searchTimeout: Duration = .seconds(10)
    ) {
        let diagnostics = DiagnosticSession()
        self.diagnostics = diagnostics
        self.preferences = preferences
        self.searchTimeout = searchTimeout
        self.isDemo = launch.demo
        self.settings = preferences.loadSettings()
        self.discovery = UnifiedDiscovery(engines: Self.engines(launch: launch, diagnostics: diagnostics))
        if launch.diagnostics {
            Task { await self.setDiagnostics(true) }
        }
    }

    /// Motori in ordine di priorità. Il mock compare solo con `--demo` o `MASCASCAN_DEMO=1`.
    static func engines(launch: LaunchOptions, diagnostics: DiagnosticSession) -> [any ScanEngine] {
        var engines: [any ScanEngine] = []
        engines.append(ESCLScanEngine(diagnostics: diagnostics))
        engines.append(BrotherScanEngine(diagnostics: diagnostics))
        engines.append(ImageCaptureScanEngine(diagnostics: diagnostics))
        if launch.demo {
            engines.append(Self.demoEngine())
        }
        return engines
    }

    /// Mock dimostrativo instradato come Image Capture: con `kind: .brother` finirebbe al motore Brother vero.
    static func demoEngine() -> MockScanEngine {
        let base = MockScanEngine.demo()
        let devices = base.devices.map { device in
            var copy = device
            copy.protocolKind = .imageCapture
            return copy
        }
        return MockScanEngine(
            kind: .imageCapture,
            devices: devices,
            capabilitiesByDevice: base.capabilitiesByDevice,
            feederPageCount: base.feederPageCount,
            stepDelay: base.stepDelay
        )
    }

    // MARK: Proprietà derivate

    var selectedEntry: ScannerEntry? { entries.first { $0.id == selectedEntryID } }
    var isBusy: Bool { isScanning || isSaving }
    var canScan: Bool { selectedEntry != nil && !isBusy }
    var canSave: Bool { !pages.isEmpty && !isBusy }
    var canClear: Bool { !pages.isEmpty && !isBusy }

    /// Come verranno scritti i file, per il pannello di salvataggio.
    var saveDescription: String? {
        let count = pages.count
        guard count > 1 else { return nil }
        switch settings.outputFormat {
        case .jpeg:
            return "Le \(count) pagine verranno salvate come \(count) file JPG numerati."
        case .pdf:
            return settings.multipagePDF
                ? "Le \(count) pagine verranno salvate in un solo PDF."
                : "Le \(count) pagine verranno salvate come \(count) PDF numerati."
        }
    }

    // MARK: Scoperta

    func start() {
        guard discoveryTask == nil else { return }
        startDiscovery()
    }

    /// Ricomincia la ricerca dopo lo stato vuoto.
    func searchAgain() {
        Task {
            await discovery.stop()
            discoveryTask = nil
            startDiscovery()
        }
    }

    private func startDiscovery() {
        searchTimedOut = false
        statusMessage = "Ricerca scanner in corso…"
        discoveryTask = Task { [discovery] in
            for await snapshot in await discovery.updates() {
                self.apply(snapshot)
            }
        }
        timeoutTask?.cancel()
        timeoutTask = Task { [searchTimeout] in
            try? await Task.sleep(for: searchTimeout)
            guard !Task.isCancelled, self.entries.isEmpty else { return }
            self.searchTimedOut = true
            self.statusMessage = "Nessuno scanner trovato"
            self.logNote("Nessuno scanner trovato dopo \(searchTimeout.components.seconds) s")
        }
    }

    private func apply(_ snapshot: [ScannerEntry]) {
        entries = snapshot
        if !snapshot.isEmpty { searchTimedOut = false }
        logNote("Scanner trovati: " + (snapshot.isEmpty ? "nessuno" : snapshot.map(Self.describe).joined(separator: "; ")))

        let current = snapshot.contains { $0.id == selectedEntryID } ? selectedEntryID : nil
        var target = current
        if !userChoseEntry {
            // Senza una scelta in questa sessione vale l'ultimo scanner scelto in passato, se c'è.
            if let saved = preferences.lastScannerKey, snapshot.contains(where: { $0.id == saved }) {
                target = saved
            } else if target == nil {
                target = snapshot.first?.id
            }
        } else if target == nil {
            target = snapshot.first?.id
        }
        if target != selectedEntryID { select(target) }

        if !isBusy, !searchTimedOut {
            statusMessage = switch snapshot.count {
            case 0: "Ricerca scanner in corso…"
            case 1: "1 scanner trovato"
            default: "\(snapshot.count) scanner trovati"
            }
        }
    }

    /// Scelta esplicita dell'utente: è l'unico caso in cui lo scanner viene ricordato.
    func chooseEntry(_ id: ScannerEntry.ID) {
        userChoseEntry = true
        preferences.lastScannerKey = id
        select(id)
    }

    private func select(_ id: ScannerEntry.ID?) {
        guard id != selectedEntryID else { return }
        selectedEntryID = id
        capabilities = nil
        guard let entry = selectedEntry else { return }
        Task { await loadCapabilities(for: entry) }
    }

    private func loadCapabilities(for entry: ScannerEntry) async {
        do throws(ScanError) {
            // Prova i collegamenti della voce in ordine e usa il primo che risponde.
            let caps = try await discovery.capabilities(for: entry).capabilities
            guard selectedEntryID == entry.id else { return }
            capabilities = caps
            settings = settings.adapted(to: caps)
        } catch {
            guard selectedEntryID == entry.id else { return }
            errorMessage = error.localizedDescription
        }
    }

    // MARK: Scansione

    func scan() {
        guard let entry = selectedEntry, canScan else { return }
        if nextScanStartsNewDocument { clearPages() }
        nextScanStartsNewDocument = false
        isScanning = true
        progress = 0
        errorMessage = nil
        let requested = capabilities.map { settings.adapted(to: $0) } ?? settings
        scanTask = Task {
            defer {
                isScanning = false
                progress = nil
                scanTask = nil
            }
            var received = 0
            do {
                logNote("Scansione su \(Self.describe(entry)): \(requested)")
                // La scoperta unificata prova i motori in ordine e ripiega da sola sul successivo.
                for try await event in discovery.scan(entry, settings: requested) {
                    switch event {
                    case let .progress(fraction, message):
                        progress = fraction
                        statusMessage = message
                    case let .page(page):
                        received += 1
                        add(page)
                    case let .finished(count):
                        statusMessage = count == 1 ? "1 pagina acquisita" : "\(count) pagine acquisite"
                    }
                }
                logNote("Scansione terminata: \(received) pagine")
            } catch {
                if Self.isCancellation(error) || Task.isCancelled {
                    // Annullare non è un errore: niente avviso, le pagine già arrivate restano.
                    statusMessage = received == 0 ? "Scansione annullata" : "Scansione annullata dopo \(received) pagine"
                    logNote("Scansione annullata dall'utente")
                } else {
                    errorMessage = error.localizedDescription
                    statusMessage = "Scansione non riuscita"
                    logNote("Scansione non riuscita: \(error.localizedDescription)")
                }
            }
        }
    }

    func cancelScan() {
        scanTask?.cancel()
    }

    static func isCancellation(_ error: any Error) -> Bool {
        if error is CancellationError { return true }
        if let scanError = error as? ScanError, scanError == .cancelled { return true }
        return false
    }

    // MARK: Pagine

    private func add(_ page: ScannedPage) {
        pages.append(page)
        selectedPageID = page.id
        renderPreview(of: page)
    }

    /// Numero da mostrare per una pagina: posizione nel documento, partendo da 1.
    func pageNumber(of page: ScannedPage) -> Int {
        (pages.firstIndex { $0.id == page.id } ?? 0) + 1
    }

    func deletePage(_ id: ScannedPage.ID) {
        guard !isBusy, let index = pages.firstIndex(where: { $0.id == id }) else { return }
        pages.remove(at: index)
        previews[id] = nil
        if selectedPageID == id {
            selectedPageID = pages.isEmpty ? nil : pages[min(index, pages.count - 1)].id
        }
        statusMessage = pages.isEmpty ? "Documento vuoto" : (pages.count == 1 ? "1 pagina" : "\(pages.count) pagine")
    }

    func deleteSelectedPage() {
        if let id = selectedPageID { deletePage(id) }
    }

    /// Nuovo documento: toglie tutte le pagine.
    func clearPages() {
        guard !isBusy else { return }
        pages = []
        previews = [:]
        selectedPageID = nil
        previewGeneration += 1
    }

    // MARK: Anteprime

    private func renderPreview(of page: ScannedPage) {
        let mode = settings.colorMode
        let generation = previewGeneration
        Task {
            let rendered = await Self.render(page, mode: mode)
            guard generation == previewGeneration, pages.contains(where: { $0.id == page.id }) else { return }
            previews[page.id] = rendered?.image
        }
    }

    private func refreshAllPreviews() {
        previewGeneration += 1
        for page in pages { renderPreview(of: page) }
    }

    /// Fuori dal main actor: decodifica, riduzione e conversione del colore.
    nonisolated private static func render(_ page: ScannedPage, mode: ColorMode) async -> PreviewImage? {
        guard let image = try? PreviewRenderer.render(page, mode: mode) else { return nil }
        return PreviewImage(image: image)
    }

    // MARK: Salvataggio

    /// Salva il documento dove sceglie l'utente.
    func save() { save(thenMail: false) }

    /// Salva il documento dove sceglie l'utente, poi apre una nuova email con i file salvati in allegato.
    func saveAndSend() { save(thenMail: true) }

    private func save(thenMail: Bool) {
        guard canSave else { return }
        let panel = NSSavePanel()
        panel.title = thenMail ? "Salva e invia per email" : "Salva scansione"
        panel.prompt = thenMail ? "Salva e invia" : "Salva"
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.allowedContentTypes = [settings.outputFormat == .pdf ? .pdf : .jpeg]
        panel.nameFieldStringValue = "Scansione \(Self.fileDate()).\(settings.outputFormat.fileExtension)"
        if let description = saveDescription { panel.message = description }
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let snapshot = pages
        let current = settings
        isSaving = true
        statusMessage = "Salvataggio in corso…"
        Task {
            defer { isSaving = false }
            do throws(ScanError) {
                let written = try await Self.export(snapshot, settings: current, to: url)
                nextScanStartsNewDocument = true
                statusMessage = written.count == 1 ? "Salvato \(written[0].lastPathComponent)" : "Salvati \(written.count) file"
                logNote("Salvati: " + written.map(\.path).joined(separator: ", "))
                if thenMail { sendByMail(written) }
            } catch {
                errorMessage = error.localizedDescription
                statusMessage = "Salvataggio non riuscito"
                logNote("Salvataggio non riuscito: \(error.localizedDescription)")
            }
        }
    }

    /// Apre l'email con i file allegati; se non si può, lo dice e offre di mostrarli nel Finder.
    private func sendByMail(_ files: [URL]) {
        lastSentFiles = files
        let subject = files.count == 1
            ? files[0].deletingPathExtension().lastPathComponent
            : "Scansione (\(files.count) file)"
        let opened = mailComposer.compose(attachments: files, subject: subject) { [weak self] message in
            guard let self else { return }
            self.mailProblem = message
            self.statusMessage = "Salvato, ma l'email non è partita"
            self.logNote("Email non preparata: \(message)")
        }
        if opened {
            statusMessage = files.count == 1 ? "Email pronta con il file allegato" : "Email pronta con \(files.count) file allegati"
            logNote("Email aperta con \(files.count) allegati")
        }
    }

    func revealLastSentFiles() {
        guard !lastSentFiles.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(lastSentFiles)
    }

    /// Fuori dal main actor: converte nel modo colore scelto e scrive con `PageExporter`.
    nonisolated private static func export(_ pages: [ScannedPage], settings: ScanSettings, to url: URL) async throws(ScanError) -> [URL] {
        let converted = try ColorConversion.convertedPages(pages, to: settings.colorMode)
        return try PageExporter.write(converted, settings: settings, to: url)
    }

    private static func fileDate() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "it_IT")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return formatter.string(from: Date())
    }

    // MARK: Diagnostica

    static var logsFolder: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/MascaScan", isDirectory: true)
    }

    func setDiagnostics(_ on: Bool) async {
        if on {
            guard diagnosticFileURL == nil else { return }
            let url = Self.logsFolder.appendingPathComponent("diagnostica \(Self.fileDate()).txt")
            let log = await diagnostics.start(fileURL: url)
            diagnosticFileURL = url
            let info = Bundle.main.infoDictionary
            let version = info?["CFBundleShortVersionString"] as? String ?? "?"
            let build = info?["CFBundleVersion"] as? String ?? "?"
            await log.note("MascaScan \(version) (\(build)), \(ProcessInfo.processInfo.operatingSystemVersionString)")
            await log.note("Scanner già noti: " + (entries.isEmpty ? "nessuno" : entries.map(Self.describe).joined(separator: "; ")))
        } else {
            guard diagnosticFileURL != nil else { return }
            if let log = await diagnostics.current { await log.note("Modalità diagnostica spenta") }
            await diagnostics.stop()
            diagnosticFileURL = nil
        }
    }

    func revealDiagnosticLog() {
        if let url = diagnosticFileURL {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            openLogsFolder()
        }
    }

    func openLogsFolder() {
        let folder = Self.logsFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    /// Annota un evento dell'app nel registro, se la modalità diagnostica è attiva.
    private func logNote(_ message: String) {
        guard isDiagnosticsOn else { return }
        Task { [diagnostics] in
            if let log = await diagnostics.current { await log.note(message) }
        }
    }

    // MARK: Descrizioni

    static func describe(_ endpoint: ScannerEndpoint) -> String {
        switch endpoint {
        case let .network(host, port, useTLS, _): "\(host):\(port)\(useTLS ? " (TLS)" : "")"
        case .local: "dispositivo locale"
        }
    }

    static func describe(_ entry: ScannerEntry) -> String {
        let device = entry.preferred
        return "\(entry.displayName) [\(device.protocolKind.displayName), \(describe(device.endpoint))]"
    }
}

/// Opzioni di avvio: `--demo` (o `MASCASCAN_DEMO=1`) aggiunge gli scanner finti,
/// `--diagnostica` accende subito la modalità diagnostica.
struct LaunchOptions: Sendable {
    var demo: Bool
    var diagnostics: Bool

    static var current: LaunchOptions {
        let info = ProcessInfo.processInfo
        return LaunchOptions(
            demo: info.arguments.contains("--demo") || info.environment["MASCASCAN_DEMO"] == "1",
            diagnostics: info.arguments.contains("--diagnostica")
        )
    }
}

/// `CGImage` è immutabile: si può passare tra contesti di concorrenza.
struct PreviewImage: @unchecked Sendable {
    let image: CGImage
}
