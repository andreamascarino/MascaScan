import Foundation

/// Direzione di un pacchetto nello scambio di protocollo.
public enum LogDirection: String, Sendable {
    case sent = ">>"
    case received = "<<"
    case note = "--"
}

/// Registro diagnostico dello scambio di protocollo. Scrive testo leggibile (esadecimale + ASCII)
/// in memoria e, se indicato, in un file. Pensato per un solo giro di prova sul Mac di Andrea.
public actor DiagnosticLog {
    private var lines: [String] = []
    private let fileURL: URL?
    private let maxBytesPerEntry: Int
    private let clock: @Sendable () -> Date

    public init(fileURL: URL? = nil, maxBytesPerEntry: Int = 4096, clock: @escaping @Sendable () -> Date = Date.init) {
        self.fileURL = fileURL
        self.maxBytesPerEntry = maxBytesPerEntry
        self.clock = clock
        if let fileURL {
            _ = FileManager.default.createFile(atPath: fileURL.path, contents: nil)
        }
    }

    public func note(_ message: String) {
        append("\(timestamp()) -- \(message)")
    }

    public func record(_ direction: LogDirection, _ data: Data, label: String = "") {
        let header = "\(timestamp()) \(direction.rawValue) \(label.isEmpty ? "" : label + " ")\(data.count) byte"
        var entry = [header]
        let shown = data.prefix(maxBytesPerEntry)
        entry.append(contentsOf: Self.hexDump(shown))
        if data.count > shown.count {
            entry.append("   … altri \(data.count - shown.count) byte omessi")
        }
        append(entry.joined(separator: "\n"))
    }

    public var text: String { lines.joined(separator: "\n") + (lines.isEmpty ? "" : "\n") }

    /// Formato: offset, 16 byte in esadecimale, poi ASCII stampabile.
    public static func hexDump(_ data: Data) -> [String] {
        let bytes = [UInt8](data)
        var result: [String] = []
        var offset = 0
        while offset < bytes.count {
            let chunk = bytes[offset..<min(offset + 16, bytes.count)]
            let hex = chunk.map { byte in
                let s = String(byte, radix: 16, uppercase: true)
                return s.count == 1 ? "0" + s : s
            }.joined(separator: " ")
            let ascii = String(chunk.map { (0x20...0x7E).contains($0) ? Character(UnicodeScalar($0)) : "." })
            let off = String(offset, radix: 16)
            let paddedOffset = String(repeating: "0", count: max(0, 6 - off.count)) + off
            let paddedHex = hex.padding(toLength: 16 * 3 - 1, withPad: " ", startingAt: 0)
            result.append("   \(paddedOffset)  \(paddedHex)  \(ascii)")
            offset += 16
        }
        return result
    }

    private func timestamp() -> String {
        let t = clock().timeIntervalSince1970
        return String(format: "%.3f", t)
    }

    private func append(_ entry: String) {
        lines.append(entry)
        guard let fileURL, let data = (entry + "\n").data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: fileURL) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        }
    }
}
