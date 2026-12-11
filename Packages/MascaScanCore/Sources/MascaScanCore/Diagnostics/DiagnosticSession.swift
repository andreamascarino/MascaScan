import Foundation

/// Interruttore condiviso della modalità diagnostica. L'app lo accende e lo spegne;
/// i motori leggono `current` all'inizio di ogni connessione e, se c'è, ci registrano lo scambio.
public actor DiagnosticSession {
    public private(set) var current: DiagnosticLog?
    public private(set) var fileURL: URL?

    public init() {}

    /// Avvia un nuovo registro su file (la cartella viene creata se manca).
    @discardableResult
    public func start(fileURL: URL) -> DiagnosticLog {
        try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let log = DiagnosticLog(fileURL: fileURL)
        current = log
        self.fileURL = fileURL
        return log
    }

    public func stop() {
        current = nil
        fileURL = nil
    }
}
