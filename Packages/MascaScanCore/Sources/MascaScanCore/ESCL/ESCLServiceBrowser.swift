import Foundation

/// Fonte degli scanner eSCL annunciati in rete (`_uscan._tcp` e `_uscans._tcp`). Quella vera usa Bonjour;
/// i test ne usano una finta.
public protocol ESCLServiceBrowser: Sendable {
    /// Ogni chiamata restituisce un flusso nuovo, aperto finché la ricerca continua.
    func events() -> AsyncStream<DiscoveryEvent>
}
