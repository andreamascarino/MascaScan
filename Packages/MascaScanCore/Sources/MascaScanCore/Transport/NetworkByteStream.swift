#if canImport(Network)
import Foundation
import Network

/// Esegue una continuazione una volta sola, chiunque arrivi prima (risposta, scadenza o annullamento).
private final class OnceResumer<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        let pending = lock.withLock {
            let pending = continuation
            continuation = nil
            return pending
        }
        pending?.resume(returning: value)
    }
}

/// Connessione TCP con Network.framework. `NWConnection` vive in una classe `@unchecked Sendable`
/// protetta da un lucchetto; tutte le richiamate arrivano su una coda seriale propria.
public final class NetworkByteStream: ByteStream, @unchecked Sendable {
    private let connection: NWConnection
    private let queue: DispatchQueue
    private let receiveTimeout: Duration
    private let lock = NSLock()
    private var closed = false

    fileprivate init(connection: NWConnection, queue: DispatchQueue, receiveTimeout: Duration) {
        self.connection = connection
        self.queue = queue
        self.receiveTimeout = receiveTimeout
    }

    /// Apre la connessione e attende che sia pronta, entro `timeout`.
    static func open(host: String, port: Int, timeout: Duration, receiveTimeout: Duration) async throws(ScanError) -> NetworkByteStream {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), port > 0 else {
            throw .unreachable("porta non valida \(port)")
        }
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = max(1, Int(timeout.components.seconds))
        tcp.noDelay = true
        let parameters = NWParameters(tls: nil, tcp: tcp)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: parameters)
        let queue = DispatchQueue(label: "MascaScan.NetworkByteStream.\(host)")
        let stream = NetworkByteStream(connection: connection, queue: queue, receiveTimeout: receiveTimeout)

        let result: Result<Void, ScanError> = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, ScanError>, Never>) in
                let once = OnceResumer(continuation)
                connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        once.resume(.success(()))
                    case let .waiting(error):
                        once.resume(.failure(.unreachable("\(host):\(port) — \(error.localizedDescription)")))
                    case let .failed(error):
                        once.resume(.failure(.unreachable("\(host):\(port) — \(error.localizedDescription)")))
                    case .cancelled:
                        once.resume(.failure(.cancelled))
                    default:
                        break
                    }
                }
                connection.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout.timeInterval) {
                    once.resume(.failure(.timeout))
                }
            }
        } onCancel: {
            connection.cancel()
        }
        switch result {
        case .success:
            // Da qui in poi gli errori arrivano dalle singole letture e scritture.
            connection.stateUpdateHandler = nil
            return stream
        case let .failure(error):
            connection.stateUpdateHandler = nil
            connection.cancel()
            throw error
        }
    }

    public func send(_ data: Data) async throws(ScanError) {
        guard !isClosed else { throw .unreachable("connessione chiusa") }
        let connection = self.connection
        let result: Result<Void, ScanError> = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Result<Void, ScanError>, Never>) in
                let once = OnceResumer(continuation)
                connection.send(content: data, completion: .contentProcessed { error in
                    if let error {
                        once.resume(.failure(.unreachable("invio fallito — \(error.localizedDescription)")))
                    } else {
                        once.resume(.success(()))
                    }
                })
                queue.asyncAfter(deadline: .now() + receiveTimeout.timeInterval) {
                    once.resume(.failure(.timeout))
                }
            }
        } onCancel: {
            connection.cancel()
        }
        if Task.isCancelled { throw .cancelled }
        try result.get()
    }

    public func receive(maxLength: Int) async throws(ScanError) -> Data {
        guard !isClosed else { return Data() }
        let connection = self.connection
        let result: Result<Data, ScanError> = await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Result<Data, ScanError>, Never>) in
                let once = OnceResumer(continuation)
                connection.receive(minimumIncompleteLength: 1, maximumLength: max(1, maxLength)) { content, _, isComplete, error in
                    if let content, !content.isEmpty {
                        once.resume(.success(content))
                    } else if let error {
                        once.resume(.failure(.unreachable("ricezione fallita — \(error.localizedDescription)")))
                    } else if isComplete {
                        once.resume(.success(Data()))
                    } else {
                        once.resume(.success(Data()))
                    }
                }
                queue.asyncAfter(deadline: .now() + receiveTimeout.timeInterval) {
                    once.resume(.failure(.timeout))
                }
            }
        } onCancel: {
            connection.cancel()
        }
        if Task.isCancelled { throw .cancelled }
        if case .failure(.timeout) = result { connection.cancel() }
        return try result.get()
    }

    public func close() async {
        if markClosed() { connection.cancel() }
    }

    /// Segna la connessione come chiusa. Restituisce `true` solo la prima volta.
    private func markClosed() -> Bool {
        lock.withLock {
            let first = !closed
            closed = true
            return first
        }
    }

    private var isClosed: Bool {
        lock.withLock { closed }
    }
}

/// Apre connessioni TCP con Network.framework.
public struct NetworkByteStreamConnector: ByteStreamConnector {
    /// Attesa massima per ogni lettura o scrittura (la prima risposta dello scanner arriva dopo 4–5 s,
    /// una pagina da ADF a 600 DPI può prendere molto di più).
    public var receiveTimeout: Duration

    public init(receiveTimeout: Duration = .seconds(90)) {
        self.receiveTimeout = receiveTimeout
    }

    public func connect(host: String, port: Int, timeout: Duration) async throws(ScanError) -> any ByteStream {
        try await NetworkByteStream.open(host: host, port: port, timeout: timeout, receiveTimeout: receiveTimeout)
    }
}

extension Duration {
    /// Secondi come `TimeInterval`, per Dispatch.
    fileprivate var timeInterval: TimeInterval {
        let c = components
        return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
    }
}
#endif
