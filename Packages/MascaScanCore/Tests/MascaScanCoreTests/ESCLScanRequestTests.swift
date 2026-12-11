import Foundation
import Testing
@testable import MascaScanCore

@Suite("eSCL: richiesta di scansione")
struct ESCLScanRequestTests {
    static func caps(_ xml: String) throws -> ESCLCapabilities {
        try ESCLCapabilities(xml: Data(xml.utf8))
    }

    static func text(_ request: ESCLScanRequest, minimal: Bool = false) -> String {
        String(decoding: request.xml(minimal: minimal), as: UTF8.self)
    }

    /// Verifica che gli elementi compaiano nell'ordine dato.
    static func expectOrder(_ xml: String, _ elements: [String], sourceLocation: SourceLocation = #_sourceLocation) {
        var previous = xml.startIndex
        for element in elements {
            guard let range = xml.range(of: "<\(element)>", range: previous..<xml.endIndex) else {
                Issue.record("manca <\(element)> o è fuori ordine", sourceLocation: sourceLocation)
                return
            }
            previous = range.upperBound
        }
    }

    @Test("HP ENVY, piano A4 300 DPI a colori: ordine degli elementi, regione e versione")
    func ordineElementi() throws {
        let request = try ESCLScanRequest(
            settings: ScanSettings(source: .flatbed, colorMode: .color, resolution: 300, paperSize: .a4),
            capabilities: Self.caps(ESCLFixtures.hpEnvyPlatenOnly)
        )
        #expect(request.version == "2.63")
        #expect(request.width == 2480 && request.height == 3508)
        let xml = Self.text(request)
        #expect(xml.hasPrefix(#"<?xml version="1.0" encoding="UTF-8"?>"#))
        #expect(xml.contains(#"<scan:ScanSettings xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03" xmlns:pwg="http://www.pwg.org/schemas/2010/12/sm">"#))
        Self.expectOrder(xml, [
            "pwg:Version", "pwg:ScanRegions", "pwg:ScanRegion", "pwg:ContentRegionUnits", "pwg:XOffset", "pwg:YOffset",
            "pwg:Width", "pwg:Height", "pwg:InputSource", "scan:ColorMode", "pwg:DocumentFormat",
            "scan:DocumentFormatExt", "scan:XResolution", "scan:YResolution",
        ])
        #expect(xml.contains("<pwg:Version>2.63</pwg:Version>"))
        #expect(xml.contains("<pwg:ContentRegionUnits>escl:ThreeHundredthsOfInches</pwg:ContentRegionUnits>"))
        #expect(xml.contains("<pwg:XOffset>0</pwg:XOffset>") && xml.contains("<pwg:YOffset>0</pwg:YOffset>"))
        #expect(xml.contains("<pwg:Width>2480</pwg:Width>") && xml.contains("<pwg:Height>3508</pwg:Height>"))
        #expect(xml.contains("<pwg:InputSource>Platen</pwg:InputSource>"))
        #expect(xml.contains("<scan:ColorMode>RGB24</scan:ColorMode>"))
        #expect(xml.contains("<pwg:DocumentFormat>image/jpeg</pwg:DocumentFormat>"))
        #expect(xml.contains("<scan:DocumentFormatExt>image/jpeg</scan:DocumentFormatExt>"))
        #expect(xml.contains("<scan:XResolution>300</scan:XResolution>") && xml.contains("<scan:YResolution>300</scan:YResolution>"))
        #expect(!xml.contains("Duplex"))
        #expect(!xml.contains("Intent"))
    }

    @Test("l'XML della richiesta si rilegge con il nostro parser")
    func xmlBenFormato() throws {
        let request = try ESCLScanRequest(settings: ScanSettings(source: .feeder), capabilities: Self.caps(ESCLFixtures.hpOfficeJetWithADF))
        for minimal in [false, true] {
            let root = try ESCLXML.parse(request.xml(minimal: minimal), what: "prova")
            #expect(root.name == "ScanSettings")
            #expect(root.childValue("InputSource") == "Feeder")
        }
    }

    @Test("alimentatore: Feeder, Duplex false e risoluzione della sorgente scelta")
    func alimentatore() throws {
        let caps = try Self.caps(ESCLFixtures.hpOfficeJetWithADF)
        let feeder = try ESCLScanRequest(settings: ScanSettings(source: .feeder, resolution: 600, paperSize: .legal), capabilities: caps)
        #expect(feeder.resolution == 300)
        #expect(feeder.height == 4200)
        let xml = Self.text(feeder)
        #expect(xml.contains("<pwg:InputSource>Feeder</pwg:InputSource>"))
        #expect(xml.contains("<scan:Duplex>false</scan:Duplex>"))
        Self.expectOrder(xml, ["scan:YResolution", "scan:Duplex"])
        // Il piano dello stesso scanner arriva a 600.
        let platen = try ESCLScanRequest(settings: ScanSettings(source: .flatbed, resolution: 600, paperSize: .legal), capabilities: caps)
        #expect(platen.resolution == 600)
        #expect(platen.width == 2550 && platen.height == 3508)
    }

    @Test("risoluzione più vicina; a parità la più alta")
    func risoluzioneVicina() throws {
        let caps = try Self.caps(ESCLFixtures.hpEnvyPlatenOnly)
        func res(_ dpi: Int) throws -> Int {
            try ESCLScanRequest(settings: ScanSettings(resolution: dpi), capabilities: caps).resolution
        }
        #expect(try res(150) == 200)
        #expect(try res(250) == 300)
        #expect(try res(400) == 300)
        #expect(try res(2400) == 1200)
        #expect(try res(50) == 75)
        #expect(try res(600) == 600)
    }

    @Test("regione limitata ai minimi e massimi della sorgente")
    func regioneLimitata() throws {
        let xml = """
        <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"><scan:Platen><scan:PlatenInputCaps>
        <scan:MinWidth>2000</scan:MinWidth><scan:MaxWidth>2400</scan:MaxWidth><scan:MinHeight>2600</scan:MinHeight><scan:MaxHeight>3000</scan:MaxHeight>
        </scan:PlatenInputCaps></scan:Platen></scan:ScannerCapabilities>
        """
        let caps = try Self.caps(xml)
        let a5 = try ESCLScanRequest(settings: ScanSettings(paperSize: .a5), capabilities: caps)
        #expect(a5.width == 2000 && a5.height == 2600)
        let a4 = try ESCLScanRequest(settings: ScanSettings(paperSize: .a4), capabilities: caps)
        #expect(a4.width == 2400 && a4.height == 3000)
    }

    @Test("modo colore: ripiego verso un modo più ricco, mai il bianco e nero a 1 bit in JPEG")
    func ripiegoColore() {
        // Bianco e nero in JPEG: si chiedono i grigi anche se lo scanner dichiara BlackAndWhite1.
        #expect(ESCLScanRequest.colorMode(for: .blackAndWhite, available: [.blackAndWhite1, .grayscale8, .rgb24], format: "image/jpeg") == .grayscale8)
        // In PNG il bianco e nero a 1 bit va bene.
        #expect(ESCLScanRequest.colorMode(for: .blackAndWhite, available: [.blackAndWhite1, .grayscale8], format: "image/png") == .blackAndWhite1)
        #expect(ESCLScanRequest.colorMode(for: .blackAndWhite, available: [.rgb24], format: "image/png") == .rgb24)
        #expect(ESCLScanRequest.colorMode(for: .grayscale, available: [.rgb24], format: "image/jpeg") == .rgb24)
        #expect(ESCLScanRequest.colorMode(for: .grayscale, available: [.grayscale8, .rgb24], format: "image/jpeg") == .grayscale8)
        #expect(ESCLScanRequest.colorMode(for: .color, available: [.grayscale8], format: "image/jpeg") == .grayscale8)
        #expect(ESCLScanRequest.colorMode(for: .color, available: [.rgb48], format: "image/png") == .rgb48)
        #expect(ESCLScanRequest.colorMode(for: .color, available: [], format: "image/jpeg") == .rgb24)
        #expect(ESCLScanRequest.colorMode(for: .blackAndWhite, available: [], format: "image/jpeg") == .grayscale8)
    }

    @Test("ripiego del colore calcolato sui modi della sorgente scelta")
    func coloreDellaSorgente() throws {
        let caps = try Self.caps(ESCLFixtures.hpOfficeJetWithADF)
        // L'alimentatore fronte dichiara Grayscale8 (il fronte-retro solo RGB24).
        let gray = try ESCLScanRequest(settings: ScanSettings(source: .feeder, colorMode: .grayscale), capabilities: caps)
        #expect(gray.colorMode == .grayscale8)
        #expect(gray.acquiredColorMode == .grayscale)
        let envy = try Self.caps(ESCLFixtures.hpEnvyPlatenOnly)
        let bw = try ESCLScanRequest(settings: ScanSettings(colorMode: .blackAndWhite), capabilities: envy)
        #expect(bw.colorMode == .grayscale8)
    }

    @Test("formato: JPEG, poi PNG; solo PDF non supportato; elenco vuoto → JPEG")
    func formato() throws {
        let epson = try ESCLScanRequest(settings: ScanSettings(), capabilities: Self.caps(ESCLFixtures.epsonPrefixesExtOnly))
        #expect(epson.documentFormat == "image/png")
        #expect(epson.includeDocumentFormatExt)
        let xml = Self.text(epson)
        #expect(xml.contains("<pwg:DocumentFormat>image/png</pwg:DocumentFormat>"))
        #expect(xml.contains("<scan:DocumentFormatExt>image/png</scan:DocumentFormatExt>"))

        let canon = try ESCLScanRequest(settings: ScanSettings(), capabilities: Self.caps(ESCLFixtures.canonPixma))
        #expect(canon.documentFormat == "image/jpeg")
        #expect(!Self.text(canon).contains("DocumentFormatExt"))

        let sparse = try ESCLScanRequest(settings: ScanSettings(), capabilities: Self.caps(ESCLFixtures.sparse))
        #expect(sparse.documentFormat == "image/jpeg")
        #expect(sparse.version == "2.0")
        #expect(sparse.width == 2480 && sparse.height == 3508)

        #expect(throws: ScanError.unsupportedSetting("lo scanner consegna solo PDF tramite AirScan, mentre servono immagini JPEG o PNG")) {
            try ESCLScanRequest(settings: ScanSettings(), capabilities: Self.caps(ESCLFixtures.pdfOnly))
        }
    }

    @Test("alimentatore richiesto su uno scanner che non lo ha → impostazione non supportata")
    func alimentatoreAssente() throws {
        let caps = try Self.caps(ESCLFixtures.hpEnvyPlatenOnly)
        #expect(throws: ScanError.unsupportedSetting("questo scanner non ha l'alimentatore automatico dei fogli")) {
            try ESCLScanRequest(settings: ScanSettings(source: .feeder), capabilities: caps)
        }
    }

    @Test("variante minima: senza regione, DocumentFormatExt e Duplex")
    func varianteMinima() throws {
        let request = try ESCLScanRequest(settings: ScanSettings(source: .feeder), capabilities: Self.caps(ESCLFixtures.hpOfficeJetWithADF))
        let xml = Self.text(request, minimal: true)
        #expect(!xml.contains("ScanRegion"))
        #expect(!xml.contains("DocumentFormatExt"))
        #expect(!xml.contains("Duplex"))
        Self.expectOrder(xml, ["pwg:Version", "pwg:InputSource", "scan:ColorMode", "pwg:DocumentFormat", "scan:XResolution", "scan:YResolution"])
    }
}
