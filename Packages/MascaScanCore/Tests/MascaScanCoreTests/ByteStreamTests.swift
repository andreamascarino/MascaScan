import Foundation
import Testing
@testable import MascaScanCore

@Suite("Trasporto")
struct ByteStreamTests {
    @Test("Saluto per riga e risposta esatta dal flusso finto")
    func scriptedExchange() async throws {
        let stream = ScriptedByteStream(greeting: Data("+OK 200\r\n".utf8)) { request in
            request == Data("PING".utf8) ? Data([0x00, 0x02, 0x00, 0x41, 0x42]) : Data()
        }
        let log = DiagnosticLog()
        let reader = ByteReader(stream: stream, log: log)
        #expect(try await reader.readLine() == Data("+OK 200".utf8))
        try await reader.write(Data("PING".utf8), label: "ping")
        let head = try await reader.read(exactly: 3)
        #expect(head == Data([0x00, 0x02, 0x00]))
        #expect(try await reader.read(exactly: 2) == Data("AB".utf8))
        #expect(await log.text.contains(">> ping 4 byte"))
    }

    @Test("Connessione chiusa durante una lettura: errore tipizzato")
    func closedStream() async {
        let reader = ByteReader(stream: ScriptedByteStream { _ in Data() })
        await #expect(throws: ScanError.unreachable("connessione chiusa dallo scanner")) {
            _ = try await reader.read(exactly: 1)
        }
    }
}
