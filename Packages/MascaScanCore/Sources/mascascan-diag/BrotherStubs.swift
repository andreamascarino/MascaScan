// TODO integrazione: eliminare questo file
//
// Copie minime dei tipi del motore Brother, che su `main` non esistono ancora. Servono solo a far
// compilare lo strumento prima dell'integrazione: ogni operazione fallisce con `noEngineAvailable`.
// Quando il motore vero è in MascaScanCore questo file va cancellato (oppure si compila con
// `-D MASCASCAN_BROTHER_READY`).
#if !MASCASCAN_BROTHER_READY
import Foundation
import MascaScanCore

enum BrotherSource: Int, Sendable {
    case feeder = 1
    case flatbed = 2
}

struct BrotherGeometry: Sendable {
    var xResolution: Int
    var yResolution: Int
    var source: BrotherSource
    var widthMillimeters: Int
    var widthPixels: Int
    var heightMillimeters: Int
    var heightPixels: Int
}

struct BrotherRegion: Sendable {
    var x: Int
    var y: Int
    var width: Int
    var height: Int
}

struct BrotherPageData: Sendable {
    var index: Int
    var jpeg: Data
    var lines: Int
}

enum BrotherProtocol {
    static let port = 54921
    static let resolutions: [Int] = [100, 150, 200, 300, 600]

    static func region(for paper: PaperSize, geometry: BrotherGeometry) -> BrotherRegion {
        BrotherRegion(x: 0, y: 0, width: geometry.widthPixels, height: geometry.heightPixels)
    }
}

actor BrotherClient {
    init(stream: any ByteStream, log: DiagnosticLog? = nil) {}

    func handshake() async throws(ScanError) -> String { throw .noEngineAvailable }

    func query(resolution: Int) async throws(ScanError) -> BrotherGeometry { throw .noEngineAvailable }

    func scan(
        resolution: Int,
        region: BrotherRegion,
        feeder: Bool,
        onPage: @Sendable (BrotherPageData) -> Void
    ) async throws(ScanError) -> [BrotherPageData] { throw .noEngineAvailable }

    func close() async {}
}

#if canImport(Network)
struct NetworkByteStreamConnector: ByteStreamConnector {
    init() {}

    func connect(host: String, port: Int, timeout: Duration) async throws(ScanError) -> any ByteStream {
        throw .noEngineAvailable
    }
}
#endif
#endif
