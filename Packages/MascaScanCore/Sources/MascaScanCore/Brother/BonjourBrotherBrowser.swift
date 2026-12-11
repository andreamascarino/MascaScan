#if canImport(Network) && canImport(dnssd)
import Foundation
import Network
import dnssd

/// Scoperta degli scanner Brother annunciati su `_scanner._tcp`.
/// `NWBrowser` dà nome del servizio e TXT; il nome host (`BRN….local`), che serve come chiave del
/// dispositivo fisico, si ottiene risolvendo il servizio con `DNSServiceResolve`.
public struct BonjourBrotherBrowser: BrotherServiceBrowser {
    public static let serviceType = "_scanner._tcp"
    private let resolveTimeout: Duration

    public init(resolveTimeout: Duration = .seconds(5)) {
        self.resolveTimeout = resolveTimeout
    }

    public func events() -> AsyncStream<DiscoveryEvent> {
        let resolveTimeout = self.resolveTimeout
        return AsyncStream { continuation in
            let queue = DispatchQueue(label: "MascaScan.BonjourBrotherBrowser")
            let browser = NWBrowser(
                for: .bonjourWithTXTRecord(type: Self.serviceType, domain: nil),
                using: NWParameters()
            )
            browser.browseResultsChangedHandler = { _, changes in
                for change in changes {
                    switch change {
                    case let .added(result):
                        guard let service = ServiceInfo(result) else { continue }
                        Task {
                            guard let resolved = await DNSResolver.resolve(service, timeout: resolveTimeout) else { return }
                            let txt = service.txt.isEmpty ? resolved.txt : service.txt
                            continuation.yield(.appeared(BrotherScanEngine.device(
                                serviceName: service.name, host: resolved.host, port: resolved.port, txt: txt
                            )))
                        }
                    case let .removed(result):
                        guard let service = ServiceInfo(result) else { continue }
                        continuation.yield(.disappeared(BrotherScanEngine.deviceID(serviceName: service.name)))
                    case let .changed(old: _, new: result, flags: _):
                        guard let service = ServiceInfo(result) else { continue }
                        Task {
                            guard let resolved = await DNSResolver.resolve(service, timeout: resolveTimeout) else { return }
                            let txt = service.txt.isEmpty ? resolved.txt : service.txt
                            continuation.yield(.appeared(BrotherScanEngine.device(
                                serviceName: service.name, host: resolved.host, port: resolved.port, txt: txt
                            )))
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
            continuation.onTermination = { _ in browser.cancel() }
            browser.start(queue: queue)
        }
    }
}

/// Dati essenziali di un risultato di `NWBrowser`, copiati subito in valori `Sendable`.
private struct ServiceInfo: Sendable {
    let name: String
    let type: String
    let domain: String
    let txt: [String: String]

    init?(_ result: NWBrowser.Result) {
        guard case let .service(name, type, domain, _) = result.endpoint else { return nil }
        self.name = name
        self.type = type
        self.domain = domain.isEmpty ? "local." : domain
        if case let .bonjour(record) = result.metadata {
            self.txt = record.dictionary
        } else {
            self.txt = [:]
        }
    }
}

/// Risoluzione di un servizio Bonjour in nome host e porta con `DNSServiceResolve`.
private enum DNSResolver {
    struct Resolved: Sendable {
        let host: String
        let port: Int
        let txt: [String: String]
    }

    /// Stato condiviso tra la richiamata C e il chiamante. Tutto avviene sulla coda `queue`.
    final class Box: @unchecked Sendable {
        let queue: DispatchQueue
        var continuation: CheckedContinuation<Resolved?, Never>?
        var ref: DNSServiceRef?

        init(queue: DispatchQueue, continuation: CheckedContinuation<Resolved?, Never>) {
            self.queue = queue
            self.continuation = continuation
        }

        /// Da chiamare sulla coda `queue`.
        func finish(_ value: Resolved?) {
            guard let continuation else { return }
            self.continuation = nil
            if let ref {
                DNSServiceRefDeallocate(ref)
                self.ref = nil
            }
            continuation.resume(returning: value)
            Unmanaged.passUnretained(self).release()
        }
    }

    static func resolve(_ service: ServiceInfo, timeout: Duration) async -> Resolved? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Resolved?, Never>) in
            let queue = DispatchQueue(label: "MascaScan.DNSResolver")
            let box = Box(queue: queue, continuation: continuation)
            queue.async {
                // Riferimento in più tenuto dalla richiamata C, rilasciato in `finish`.
                let context = Unmanaged.passRetained(box).toOpaque()
                var ref: DNSServiceRef?
                let error = DNSServiceResolve(
                    &ref, 0, 0, service.name, service.type, service.domain,
                    { _, _, _, errorCode, _, hostTarget, portBigEndian, txtLength, txtRecord, context in
                        guard let context else { return }
                        let box = Unmanaged<Box>.fromOpaque(context).takeUnretainedValue()
                        guard errorCode == kDNSServiceErr_NoError, let hostTarget else {
                            box.finish(nil)
                            return
                        }
                        let host = String(cString: hostTarget)
                        let port = Int(UInt16(bigEndian: portBigEndian))
                        let txt = DNSResolver.parseTXT(txtRecord, length: Int(txtLength))
                        box.finish(Resolved(host: host, port: port, txt: txt))
                    },
                    context
                )
                guard error == kDNSServiceErr_NoError, let ref else {
                    box.finish(nil)
                    return
                }
                box.ref = ref
                DNSServiceSetDispatchQueue(ref, queue)
                queue.asyncAfter(deadline: .now() + .seconds(Int(max(1, timeout.components.seconds)))) {
                    box.finish(nil)
                }
            }
        }
    }

    /// TXT in formato DNS: sequenza di stringhe precedute dalla lunghezza, `chiave=valore`.
    static func parseTXT(_ pointer: UnsafePointer<UInt8>?, length: Int) -> [String: String] {
        guard let pointer, length > 0 else { return [:] }
        let bytes = Array(UnsafeBufferPointer(start: pointer, count: length))
        var result: [String: String] = [:]
        var index = 0
        while index < bytes.count {
            let count = Int(bytes[index])
            index += 1
            guard index + count <= bytes.count else { break }
            let entry = String(decoding: bytes[index..<(index + count)], as: UTF8.self)
            index += count
            if let equals = entry.firstIndex(of: "=") {
                result[String(entry[..<equals])] = String(entry[entry.index(after: equals)...])
            } else if !entry.isEmpty {
                result[entry] = ""
            }
        }
        return result
    }
}
#endif
