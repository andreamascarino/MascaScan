import Foundation
import Testing
@testable import MascaScanCore

@Suite("Registro diagnostico")
struct DiagnosticLogTests {
    @Test("Hex dump con offset, esadecimale e ASCII")
    func hexDump() {
        let lines = DiagnosticLog.hexDump(Data("+OK 200\r\n".utf8))
        #expect(lines.count == 1)
        #expect(lines[0].hasPrefix("   000000  2B 4F 4B 20 32 30 30 0D 0A"))
        #expect(lines[0].hasSuffix("+OK 200.."))
    }

    @Test("Scrive anche su file")
    func writesFile() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mascascan-diag-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: url) }
        let log = DiagnosticLog(fileURL: url, clock: { Date(timeIntervalSince1970: 0) })
        await log.note("connessione a BRN30055C4D3DCF.local:54921")
        await log.record(.received, Data("+OK 200\r\n".utf8))
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("0.000 -- connessione"))
        #expect(text.contains("<< 9 byte"))
        #expect(await log.text == text)
    }

    @Test("Tronca i pacchetti lunghi")
    func truncates() async {
        let log = DiagnosticLog(maxBytesPerEntry: 16)
        await log.record(.sent, Data(count: 40))
        #expect(await log.text.contains("altri 24 byte omessi"))
    }
}

@Suite("Sessione diagnostica")
struct DiagnosticSessionTests {
    @Test("Accesa crea il file, spenta non registra più")
    func startStop() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("diag-\(UUID().uuidString)/sotto")
        defer { try? FileManager.default.removeItem(at: dir.deletingLastPathComponent()) }
        let session = DiagnosticSession()
        let url = dir.appendingPathComponent("log.txt")
        let log = await session.start(fileURL: url)
        await log.note("prova")
        #expect(FileManager.default.fileExists(atPath: url.path))
        await session.stop()
        #expect(await session.current == nil)
    }
}
