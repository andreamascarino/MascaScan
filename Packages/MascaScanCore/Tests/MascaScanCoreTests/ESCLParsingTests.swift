import Foundation
import Testing
@testable import MascaScanCore

@Suite("eSCL: capacità")
struct ESCLCapabilitiesTests {
    static func parse(_ xml: String) throws -> ESCLCapabilities {
        try ESCLCapabilities(xml: Data(xml.utf8))
    }

    @Test("HP ENVY solo piano: identità, misure, modi, formati e risoluzioni")
    func hpEnvySoloPiano() throws {
        let caps = try Self.parse(ESCLFixtures.hpEnvyPlatenOnly)
        #expect(caps.version == "2.63")
        #expect(caps.makeAndModel == "HP ENVY 6000 series")
        #expect(caps.serialNumber == "TH0A1B2C3D")
        #expect(caps.uuid == "1c852a4d-b800-1f08-abcd-00110a1b2c3d")
        let platen = try #require(caps.platen)
        #expect(platen.minWidth == 8 && platen.maxWidth == 2550)
        #expect(platen.minHeight == 8 && platen.maxHeight == 3508)
        #expect(platen.colorModes == [.blackAndWhite1, .grayscale8, .rgb24])
        #expect(platen.documentFormats == ["application/pdf", "image/jpeg"])
        #expect(platen.declaresDocumentFormatExt)
        #expect(platen.resolutions == [75, 100, 200, 300, 600, 1200])
        #expect(caps.adfSimplex == nil && caps.adfDuplex == nil)
        #expect(caps.inputCaps(for: .feeder) == nil)

        let common = caps.scannerCapabilities
        #expect(common.sources == [.flatbed])
        #expect(common.colorModes == ColorMode.allCases)
        #expect(common.resolutions == [75, 100, 200, 300, 600, 1200])
        // Piano 2550×3508: A4, A5 e Letter sì, Legal no.
        #expect(common.flatbedPaperSizes == [.a4, .a5, .letter])
    }

    @Test("HP con alimentatore: fronte, fronte-retro e profili multipli del piano")
    func hpConAlimentatore() throws {
        let caps = try Self.parse(ESCLFixtures.hpOfficeJetWithADF)
        #expect(caps.version == "2.62")
        let platen = try #require(caps.platen)
        #expect(platen.profiles.count == 2)
        #expect(platen.resolutions == [75, 200, 300, 600, 1200])
        #expect(platen.colorModes == [.grayscale8, .rgb24])
        let simplex = try #require(caps.adfSimplex)
        #expect(simplex.minWidth == 1200 && simplex.maxWidth == 2550)
        #expect(simplex.minHeight == 1500 && simplex.maxHeight == 4200)
        #expect(simplex.resolutions == [75, 200, 300])
        #expect(simplex.documentFormats == ["image/jpeg", "application/pdf"])
        let duplex = try #require(caps.adfDuplex)
        #expect(duplex.maxHeight == 3600)
        #expect(duplex.resolutions == [200])
        #expect(caps.inputCaps(for: .feeder) == simplex)

        let common = caps.scannerCapabilities
        #expect(common.sources == [.flatbed, .feeder])
        #expect(common.resolutions == [75, 200, 300, 600, 1200])
        #expect(common.flatbedPaperSizes == [.a4, .a5, .letter])
    }

    @Test("intervallo di risoluzioni ridotto ai valori tipici compatibili con il passo")
    func intervalloRisoluzioni() throws {
        let caps = try Self.parse(ESCLFixtures.kyoceraRange)
        #expect(caps.platen?.resolutions == [100, 200, 300, 400, 600])
        // Piano 2551×4205: entra anche il Legal.
        #expect(caps.scannerCapabilities.flatbedPaperSizes == [.a4, .a5, .letter, .legal])
    }

    @Test("intervallo con Min, Max e Step diretti e passo 1")
    func intervalloDiretto() throws {
        let xml = """
        <scan:ScannerCapabilities xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"><scan:Platen><scan:PlatenInputCaps>
        <scan:SettingProfiles><scan:SettingProfile><scan:SupportedResolutions>
        <scan:ResolutionRange><scan:Min>75</scan:Min><scan:Max>300</scan:Max><scan:Step>1</scan:Step></scan:ResolutionRange>
        </scan:SupportedResolutions></scan:SettingProfile></scan:SettingProfiles>
        </scan:PlatenInputCaps></scan:Platen></scan:ScannerCapabilities>
        """
        #expect(try Self.parse(xml).platen?.resolutions == [75, 100, 150, 200, 300])
        // Intervallo che non contiene valori tipici: si tengono gli estremi.
        let odd = xml.replacingOccurrences(of: "<scan:Min>75</scan:Min><scan:Max>300</scan:Max>", with: "<scan:Min>90</scan:Min><scan:Max>95</scan:Max>")
        #expect(try Self.parse(odd).platen?.resolutions == [90, 95])
    }

    @Test("prefissi diversi e namespace predefinito, solo DocumentFormatExt")
    func prefissiDiversi() throws {
        let caps = try Self.parse(ESCLFixtures.epsonPrefixesExtOnly)
        #expect(caps.version == "2.6")
        #expect(caps.makeAndModel == "EPSON ET-2810 Series")
        #expect(caps.uuid == "cfe92100-67c4-11d4-a45f-e0bb9e0a1b2c")
        let platen = try #require(caps.platen)
        #expect(platen.profiles.first?.documentFormats == [])
        #expect(platen.documentFormats == ["image/png", "application/pdf"])
        #expect(platen.declaresDocumentFormatExt)
        #expect(platen.resolutions == [100, 300, 600])
        #expect(platen.maxHeight == 3507)
    }

    @Test("Canon PIXMA: scanner non HP su una sola riga")
    func canon() throws {
        let caps = try Self.parse(ESCLFixtures.canonPixma)
        #expect(caps.makeAndModel == "Canon G3010 series")
        #expect(caps.platen?.colorModes == [.rgb24, .grayscale8])
        #expect(caps.platen?.declaresDocumentFormatExt == false)
        #expect(caps.platen?.resolutions == [75, 150, 300, 600])
        // 3508 righe dell'A4 contro 3507 del piano: dentro la tolleranza del 2%.
        #expect(caps.scannerCapabilities.flatbedPaperSizes == [.a4, .a5, .letter])
    }

    @Test("campi mancanti ed elementi sconosciuti non bloccano il parsing")
    func campiMancanti() throws {
        let caps = try Self.parse(ESCLFixtures.sparse)
        #expect(caps.version == nil && caps.makeAndModel == nil)
        let platen = try #require(caps.platen)
        #expect(platen.maxWidth == nil)
        #expect(platen.colorModes == [.rgb24])
        #expect(platen.documentFormats.isEmpty)
        let common = caps.scannerCapabilities
        #expect(common.flatbedPaperSizes.isEmpty)
        #expect(common.sources == [.flatbed])
        #expect(!common.resolutions.isEmpty)
    }

    @Test("BOM, spazi iniziali e byte nulli finali sono tollerati")
    func bomESpazi() throws {
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data("\n  \r\n".utf8))
        data.append(Data(ESCLFixtures.canonPixma.utf8))
        data.append(Data([0x00, 0x00, 0x0A]))
        let caps = try ESCLCapabilities(xml: data)
        #expect(caps.makeAndModel == "Canon G3010 series")
    }

    @Test("XML non analizzabile, vuoto o di altro tipo → violazione di protocollo")
    func xmlRotto() {
        for broken in ["<scan:ScannerCapabilities><scan:Platen>", "", "   ", "<html><body>Login</body></html>", "non è XML"] {
            #expect(throws: ScanError.self) { try ESCLCapabilities(xml: Data(broken.utf8)) }
            do {
                _ = try ESCLCapabilities(xml: Data(broken.utf8))
            } catch {
                guard case .protocolViolation = error else {
                    Issue.record("errore inatteso \(error)")
                    continue
                }
            }
        }
    }

    @Test("modi colore senza distinzione tra maiuscole e minuscole")
    func modiColore() {
        #expect(ESCLColorMode(eSCLName: " rgb24 ") == .rgb24)
        #expect(ESCLColorMode(eSCLName: "Grayscale16")?.appColorMode == .grayscale)
        #expect(ESCLColorMode(eSCLName: "Sconosciuto") == nil)
    }
}

@Suite("eSCL: stato")
struct ESCLStatusTests {
    static func parse(_ xml: String) throws -> ESCLStatus {
        try ESCLStatus(xml: Data(xml.utf8))
    }

    @Test("stati generali dello scanner")
    func statiGenerali() throws {
        #expect(try Self.parse(ESCLFixtures.idle).state == .idle)
        #expect(try Self.parse(ESCLFixtures.processing).state == .processing)
        #expect(try Self.parse(ESCLFixtures.testing).state == .testing)
        #expect(try Self.parse(ESCLFixtures.stopped).state == .stopped)
        #expect(try Self.parse(ESCLFixtures.down).state == .down)
        #expect(try Self.parse(ESCLFixtures.status(state: "Strano")).state == .other("Strano"))
        #expect(try Self.parse(ESCLFixtures.processing).state.isBusy)
        #expect(try Self.parse(ESCLFixtures.testing).state.isBusy)
        #expect(try !Self.parse(ESCLFixtures.down).state.isBusy)
        #expect(try Self.parse(ESCLFixtures.idle).adfState == nil)
        #expect(try Self.parse(ESCLFixtures.idle).version == "2.63")
    }

    @Test("stati dell'alimentatore e loro errori")
    func statiAlimentatore() throws {
        let cases: [(String, ESCLAdfState, ScanError?, ScanError?)] = [
            ("ScannerAdfEmpty", .empty, .feederEmpty, .feederEmpty),
            ("ScannerAdfLoaded", .loaded, nil, nil),
            ("ScannerAdfProcessing", .processing, nil, nil),
            ("ScannerAdfJam", .jam, .paperJam, .paperJam),
            ("ScannerAdfDoorOpen", .doorOpen, .coverOpen, .coverOpen),
            ("ScannerAdfHatchOpen", .hatchOpen, .coverOpen, .coverOpen),
            ("ScannerAdfMispick", .mispick, .paperJam, .paperJam),
            ("ScannerAdfMultipickDetected", .multipickDetected, .paperJam, .paperJam),
            ("ScannerAdfDuplexPageTooShort", .duplexPageTooShort, nil, .paperJam),
            ("ScannerAdfDuplexPageTooLong", .duplexPageTooLong, nil, .paperJam),
            ("ScannerAdfInputTrayFailed", .inputTrayFailed, nil, .paperJam),
            ("ScannerAdfInputTrayOverloaded", .inputTrayOverloaded, nil,
             .unsupportedSetting("ci sono troppi fogli nell'alimentatore: togline qualcuno e riprova")),
            ("ScannerAdfQualcosa", .other("ScannerAdfQualcosa"), nil, nil),
        ]
        for (raw, expected, blocking, failure) in cases {
            let status = try Self.parse(ESCLFixtures.status(adf: raw))
            #expect(status.adfState == expected, "\(raw)")
            #expect(status.adfState?.blockingError == blocking, "\(raw)")
            #expect(status.adfState?.failureError == failure, "\(raw)")
        }
    }

    @Test("elenco dei lavori con stato, motivi e immagini")
    func elencoLavori() throws {
        let status = try Self.parse(ESCLFixtures.withJobs)
        #expect(status.state == .processing)
        #expect(status.adfState == .processing)
        #expect(status.jobs.count == 2)
        let first = status.jobs[0]
        #expect(first.jobURI == "/eSCL/ScanJobs/7f1e2d3c-0001-1000-8000-00110a1b2c3d")
        #expect(first.jobUUID == "7f1e2d3c-0001-1000-8000-00110a1b2c3d")
        #expect(first.jobState == "Completed")
        #expect(first.jobStateReasons == ["JobCompletedSuccessfully"])
        #expect(first.imagesCompleted == 2)
        #expect(first.imagesToTransfer == 0)
        #expect(status.jobs[1].jobState == "Processing")
        #expect(status.jobs[1].imagesToTransfer == 1)
    }

    @Test("stato senza State o non analizzabile → violazione di protocollo")
    func statoRotto() {
        let senzaState = """
        <scan:ScannerStatus xmlns:scan="http://schemas.hp.com/imaging/escl/2011/05/03"><scan:AdfState>ScannerAdfEmpty</scan:AdfState></scan:ScannerStatus>
        """
        #expect(throws: ScanError.protocolViolation("stato dello scanner: manca l'elemento State")) {
            try Self.parse(senzaState)
        }
        #expect(throws: ScanError.protocolViolation("stato dello scanner: XML non leggibile")) {
            try Self.parse("<scan:ScannerStatus>")
        }
    }
}
