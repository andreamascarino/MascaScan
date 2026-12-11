#if canImport(Network) && canImport(dnssd)
import Foundation
import Network
import dnssd

/// Scoperta degli scanner eSCL annunciati su `_uscan._tcp` (HTTP) e `_uscans._tcp` (HTTPS).
/// Stesso schema di `BonjourBrotherBrowser`: `NWBrowser` dà nome e TXT, il nome host si ottiene
/// con `DNSServiceResolve` (riuso di `DNSResolver`).
public struct BonjourESCLBrowser: ESCLServiceBrowser {
    private let resolveTimeout: Duration

    public init(resolveTimeout: Duration = .seconds(5)) {
        self.resolveTimeout = resolveTimeout
    }

    public func events() -> AsyncStream<DiscoveryEvent> {
        let resolveTimeout = self.resolveTimeout
        return AsyncStream { continuation in
            let queue = DispatchQueue(label: "MascaScan.BonjourESCLBrowser")
            let presence = Presence()
            let types = [ESCLDiscovery.httpServiceType, ESCLDiscovery.httpsServiceType]
            let browsers: [NWBrowser] = types.map { type in
                let browser = NWBrowser(for: .bonjourWithTXTRecord(type: type, domain: nil), using: NWParameters())
                browser.browseResultsChangedHandler = { _, changes in
                    for change in changes {
                        switch change {
                        case let .added(result):
                            guard let service = ServiceInfo(result) else { continue }
                            presence.add(Self.key(result))
                            Self.announce(service, timeout: resolveTimeout, continuation: continuation)
                        case let .changed(old: _, new: result, flags: _):
                            guard let service = ServiceInfo(result) else { continue }
                            presence.add(Self.key(result))
                            Self.announce(service, timeout: resolveTimeout, continuation: continuation)
                        case let .removed(result):
                            guard let service = ServiceInfo(result) else { continue }
                            // Lo stesso servizio può essere visibile su più interfacce: sparisce solo con l'ultima.
                            if presence.remove(Self.key(result)) {
                                continuation.yield(.disappeared(
                                    ESCLDiscovery.deviceID(serviceName: service.name, serviceType: service.type)
                                ))
                            }
                        case .identical:
                            break
                        @unknown default:
                            break
                        }
                    }
                }
                browser.stateUpdateHandler = { state in
                    if case .failed = state { continuation.finish() }
                }
                return browser
            }
            continuation.onTermination = { _ in browsers.forEach { $0.cancel() } }
            browsers.forEach { $0.start(queue: queue) }
        }
    }

    private static func announce(
        _ service: ServiceInfo,
        timeout: Duration,
        continuation: AsyncStream<DiscoveryEvent>.Continuation
    ) {
        Task {
            guard let resolved = await DNSResolver.resolve(service, timeout: timeout) else { return }
            let txt = service.txt.isEmpty ? resolved.txt : service.txt
            continuation.yield(.appeared(ESCLDiscovery.device(
                serviceName: service.name, serviceType: service.type,
                host: resolved.host, port: resolved.port, txt: txt
            )))
        }
    }

    /// Identifica un risultato di ricerca: id del dispositivo più interfaccia di rete.
    private static func key(_ result: NWBrowser.Result) -> PresenceKey {
        guard case let .service(name, type, _, interface) = result.endpoint else {
            return PresenceKey(device: "", interface: "")
        }
        return PresenceKey(
            device: ESCLDiscovery.deviceID(serviceName: name, serviceType: type).rawValue,
            interface: interface?.name ?? ""
        )
    }
}

private struct PresenceKey: Hashable, Sendable {
    let device: String
    let interface: String
}

/// Tiene il conto delle interfacce su cui ogni servizio è visibile.
private final class Presence: @unchecked Sendable {
    private let lock = NSLock()
    private var interfaces: [String: Set<String>] = [:]

    func add(_ key: PresenceKey) {
        lock.lock(); defer { lock.unlock() }
        interfaces[key.device, default: []].insert(key.interface)
    }

    /// Vero se il servizio non è più visibile su nessuna interfaccia.
    func remove(_ key: PresenceKey) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard var set = interfaces[key.device] else { return true }
        set.remove(key.interface)
        if set.isEmpty {
            interfaces[key.device] = nil
            return true
        }
        interfaces[key.device] = set
        return false
    }
}
#endif
