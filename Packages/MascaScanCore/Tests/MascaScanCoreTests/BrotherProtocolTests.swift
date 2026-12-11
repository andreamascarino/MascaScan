import Foundation
import Testing
@testable import MascaScanCore

@Suite("Protocollo Brother")
struct BrotherProtocolTests {
    @Test("il comando di interrogazione ha la forma ESC I … 0x80")
    func comandoInterrogazione() {
        let expected = Data([0x1B]) + Data("I\nR=300,300\nM=CGRAY\n".utf8) + Data([0x80])
        #expect(BrotherProtocol.queryCommand(resolution: 300) == expected)
    }

    @Test("il comando di scansione dal piano chiede il rettangolo in pixel")
    func comandoScansionePiano() {
        let region = BrotherRegion(x: 0, y: 0, width: 2480, height: 3437)
        let command = BrotherProtocol.scanCommand(resolution: 300, region: region, feeder: false)
        let text = String(decoding: command.dropFirst().dropLast(), as: UTF8.self)
        #expect(command.first == 0x1B)
        #expect(command.last == 0x80)
        #expect(text == "X\nR=300,300\nM=CGRAY\nC=JPEG\nJ=MID\nB=50\nN=50\nA=0,0,2480,3437\nS=NORMAL_SCAN\nP=0\nG=0\nL=128\n")
    }

    @Test("con l'ADF la regione chiede y1 = y2 = 0")
    func comandoScansioneADF() {
        let region = BrotherRegion(x: 16, y: 40, width: 1232, height: 0)
        let text = String(decoding: BrotherProtocol.scanCommand(resolution: 150, region: region, feeder: true), as: UTF8.self)
        #expect(text.contains("\nA=16,0,1248,0\n"))
        #expect(text.contains("\nR=150,150\n"))
    }

    @Test("geometria del piano")
    func geometriaPiano() throws {
        let g = try BrotherProtocol.parseGeometry(Data("300,300,2,209,2480,291,3437,".utf8) + Data([0]))
        #expect(g == BrotherGeometry(xResolution: 300, yResolution: 300, source: .flatbed, widthMillimeters: 209,
                                     widthPixels: 2480, heightMillimeters: 291, heightPixels: 3437))
    }

    @Test("geometria con carta nell'ADF: altezza zero")
    func geometriaADF() throws {
        let g = try BrotherProtocol.parseGeometry(Data("150,150,1,209,1240,0,0,".utf8))
        #expect(g.source == .feeder)
        #expect(g.heightPixels == 0)
        #expect(g.widthPixels == 1240)
    }

    @Test("geometrie non valide", arguments: [
        "", "300,300,2", "300,300,2,209,abc,291,3437,", "300,300,3,209,2480,291,3437,",
        "300,300,2,209,2480,291,0,", "0,300,2,209,2480,291,3437,", "300,300,2,209,8,291,3437,",
    ])
    func geometrieNonValide(_ text: String) {
        #expect(throws: ScanError.self) { try BrotherProtocol.parseGeometry(Data(text.utf8)) }
    }

    @Test("regione A4 a 300 DPI: larghezza piena, altezza limitata ai 291 mm del piano")
    func regioneA4() {
        let g = BrotherGeometry(xResolution: 300, yResolution: 300, source: .flatbed, widthMillimeters: 209,
                                widthPixels: 2480, heightMillimeters: 291, heightPixels: 3437)
        #expect(BrotherProtocol.region(for: .a4, geometry: g) == BrotherRegion(x: 0, y: 0, width: 2480, height: 3437))
    }

    @Test("regione A5 a 150 DPI: larghezza multipla di 16")
    func regioneA5() {
        let g = BrotherGeometry(xResolution: 150, yResolution: 150, source: .flatbed, widthMillimeters: 209,
                                widthPixels: 1240, heightMillimeters: 291, heightPixels: 1718)
        let r = BrotherProtocol.region(for: .a5, geometry: g)
        #expect(r.width % 16 == 0)
        #expect(r.width == 864)   // 148 mm a 150 DPI = 874 → 864
        #expect(r.height == 1240) // 210 mm a 150 DPI
    }

    @Test("regione con l'ADF: altezza zero")
    func regioneADF() {
        let g = BrotherGeometry(xResolution: 150, yResolution: 150, source: .feeder, widthMillimeters: 209,
                                widthPixels: 1240, heightMillimeters: 0, heightPixels: 0)
        #expect(BrotherProtocol.region(for: .a4, geometry: g) == BrotherRegion(x: 0, y: 0, width: 1232, height: 0))
    }

    @Test("risoluzione più vicina", arguments: [(250, 300), (75, 100), (1200, 600), (175, 200), (300, 300)])
    func risoluzionePiuVicina(_ pair: (Int, Int)) {
        #expect(BrotherProtocol.nearestResolution(pair.0) == pair.1)
    }

    @Test("saluto: +OK va bene, -NG è occupato, il resto è un errore di protocollo")
    func saluto() throws {
        try BrotherProtocol.checkGreeting("+OK 200")
        #expect(throws: ScanError.busy) { try BrotherProtocol.checkGreeting("-NG 401") }
        #expect(throws: ScanError.self) { try BrotherProtocol.checkGreeting("HTTP/1.1 400") }
    }

    @Test("codici di stato del dispositivo")
    func codiciStato() {
        #expect(BrotherProtocol.error(forStatus: 0xC2) == .feederEmpty)
        #expect(BrotherProtocol.error(forStatus: 0xC3) == .paperJam)
        #expect(BrotherProtocol.error(forStatus: 0xC4) == .coverOpen)
        #expect(BrotherProtocol.error(forStatus: 0x83) == .protocolViolation("lo scanner ha risposto con lo stato 0x83"))
    }

    @Test("intestazione di un record di dati: andata e ritorno")
    func intestazioneRecord() {
        let record = BrotherProtocol.encodeDataRecord(page: 2, lines: 70_000, payload: Data([1, 2, 3]))
        #expect(record.count == 15)
        #expect([UInt8](record.prefix(6)) == [0x64, 0x07, 0x00, 0x02, 0x00, 0x84])
        let parsed = BrotherProtocol.parseDataHeader(record.prefix(12))
        #expect(parsed.page == 2)
        #expect(parsed.lines == 70_000)
        #expect(parsed.length == 3)
    }
}
