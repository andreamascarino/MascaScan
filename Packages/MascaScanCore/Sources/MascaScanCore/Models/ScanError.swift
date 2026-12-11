import Foundation

/// Errori tipizzati di tutti i motori. I messaggi sono in italiano perché arrivano all'utente.
public enum ScanError: Error, Sendable, Hashable, LocalizedError {
    case deviceNotFound(String)
    case unreachable(String)
    case timeout
    case busy
    case cancelled
    case feederEmpty
    case paperJam
    case coverOpen
    case unsupportedSetting(String)
    case protocolViolation(String)
    case noEngineAvailable
    case io(String)

    public var errorDescription: String? {
        switch self {
        case let .deviceNotFound(name): "Scanner non trovato: \(name)."
        case let .unreachable(detail): "Impossibile raggiungere lo scanner (\(detail))."
        case .timeout: "Lo scanner non ha risposto in tempo."
        case .busy: "Lo scanner è occupato. Riprova tra poco."
        case .cancelled: "Scansione annullata."
        case .feederEmpty: "Non ci sono fogli nell'alimentatore."
        case .paperJam: "Carta inceppata nell'alimentatore."
        case .coverOpen: "Il coperchio dello scanner è aperto."
        case let .unsupportedSetting(detail): "Impostazione non supportata: \(detail)."
        case let .protocolViolation(detail): "Risposta inattesa dallo scanner: \(detail)."
        case .noEngineAvailable: "Nessun motore di scansione disponibile per questo dispositivo."
        case let .io(detail): "Errore di lettura o scrittura: \(detail)."
        }
    }
}
