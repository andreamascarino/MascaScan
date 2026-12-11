import Foundation

/// Evento di scoperta emesso da un motore.
public enum DiscoveryEvent: Sendable, Hashable {
    case appeared(ScannerDevice)
    case disappeared(ScannerID)
}

/// Interfaccia comune ai tre motori (eSCL, Brother nativo, ImageCaptureCore) e al mock.
///
/// Regole per chi implementa:
/// - `discoveryEvents()` può essere chiamato più volte; ogni chiamata restituisce un flusso nuovo.
///   Il flusso resta aperto finché il motore continua a cercare (il mock lo chiude subito).
/// - Gli errori di `scan` sono sempre `ScanError`.
/// - La cancellazione del task che consuma `scan` deve interrompere la scansione e liberare la connessione.
public protocol ScanEngine: Sendable {
    var kind: ScannerProtocolKind { get }

    func discoveryEvents() -> AsyncStream<DiscoveryEvent>

    func capabilities(of device: ScannerDevice) async throws(ScanError) -> ScannerCapabilities

    func scan(_ device: ScannerDevice, settings: ScanSettings) -> AsyncThrowingStream<ScanEvent, any Error>
}

extension ScanEngine {
    /// Esegue una scansione completa e restituisce le pagine, inoltrando l'avanzamento.
    public func scanAllPages(
        _ device: ScannerDevice,
        settings: ScanSettings,
        onProgress: @Sendable (Double?, String) -> Void = { _, _ in }
    ) async throws(ScanError) -> [ScannedPage] {
        var pages: [ScannedPage] = []
        do {
            for try await event in scan(device, settings: settings) {
                switch event {
                case let .progress(fraction, message): onProgress(fraction, message)
                case let .page(page): pages.append(page)
                case .finished: break
                }
            }
        } catch let error as ScanError {
            throw error
        } catch is CancellationError {
            throw .cancelled
        } catch {
            throw .io(String(describing: error))
        }
        return pages
    }
}
