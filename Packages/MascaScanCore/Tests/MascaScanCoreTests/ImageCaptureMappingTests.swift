import Foundation
import Testing
@testable import MascaScanCore

@Suite("ImageCaptureMapping")
struct ImageCaptureMappingTests {

    // MARK: Errori

    @Test("Scanner in uso da un utente locale o remoto diventa occupato")
    func occupatoDaCodice() {
        #expect(ImageCaptureMapping.scanError(code: -9925, description: "") == .busy)
        #expect(ImageCaptureMapping.scanError(code: -9926, description: "") == .busy)
        #expect(ImageCaptureMapping.scanError(code: -9914, description: "") == .busy)
        #expect(ImageCaptureMapping.scanError(code: -9954, description: "") == .busy)
    }

    @Test("Occupato riconosciuto dal testo, in inglese e in italiano")
    func occupatoDaTesto() {
        #expect(ImageCaptureMapping.scanError(code: -1, description: "The scanner is busy") == .busy)
        #expect(ImageCaptureMapping.scanError(code: -1, description: "Device in use by another application") == .busy)
        #expect(ImageCaptureMapping.scanError(code: -1, description: "Lo scanner è occupato") == .busy)
    }

    @Test("Timeout di comunicazione e annullamento hanno il loro caso")
    func timeoutEAnnullamento() {
        #expect(ImageCaptureMapping.scanError(code: -9923, description: "x") == .timeout)
        #expect(ImageCaptureMapping.scanError(code: -9924, description: "x") == .cancelled)
        #expect(ImageCaptureMapping.scanError(code: -9937, description: "x") == .cancelled)
    }

    @Test("Alimentatore vuoto riconosciuto dal testo")
    func alimentatoreVuoto() {
        for text in ["No paper in the document feeder", "Out of paper", "ADF empty", "Feeder is empty",
                     "Nessun foglio nell'alimentatore", "Alimentatore vuoto"] {
            #expect(ImageCaptureMapping.scanError(code: -9931, description: text) == .feederEmpty, "\(text)")
        }
    }

    @Test("Inceppamento riconosciuto dal testo anche se il codice è generico")
    func inceppamento() {
        #expect(ImageCaptureMapping.scanError(code: -9931, description: "Paper jam") == .paperJam)
        #expect(ImageCaptureMapping.scanError(code: -9927, description: "Carta inceppata") == .paperJam)
    }

    @Test("Coperchio aperto riconosciuto dal testo")
    func coperchio() {
        #expect(ImageCaptureMapping.scanError(code: -9931, description: "The cover is open") == .coverOpen)
        #expect(ImageCaptureMapping.scanError(code: -1, description: "Coperchio dello scanner aperto") == .coverOpen)
        #expect(ImageCaptureMapping.scanError(code: -1, description: "ADF lid open") == .coverOpen)
    }

    @Test("Dispositivo scomparso o sessione non aperta diventa irraggiungibile")
    func irraggiungibile() {
        for code in [-9900, -9901, -9902, -9921, -9927, -9958] {
            let error = ImageCaptureMapping.scanError(code: code, description: "Errore")
            guard case .unreachable = error else {
                Issue.record("codice \(code) → \(error)")
                continue
            }
        }
        guard case .unreachable = ImageCaptureMapping.scanError(code: -1, description: "Device disconnected") else {
            Issue.record("testo «disconnected» non riconosciuto")
            return
        }
    }

    @Test("Il resto diventa errore di lettura o scrittura con testo e codice")
    func restoIO() {
        #expect(ImageCaptureMapping.scanError(code: -9931, description: "Qualcosa è andato storto")
                == .io("Qualcosa è andato storto (codice -9931)"))
        #expect(ImageCaptureMapping.scanError(code: 0, description: "") == .io("errore di Image Capture"))
    }

    @Test("Un NSError viene tradotto con codice e testo; un ScanError passa invariato")
    func daErroreQualsiasi() {
        let nsError = NSError(domain: "com.apple.ImageCaptureCore", code: -9925,
                              userInfo: [NSLocalizedDescriptionKey: "In use"])
        #expect(ImageCaptureMapping.scanError(from: nsError) == .busy)
        #expect(ImageCaptureMapping.scanError(from: ScanError.paperJam) == .paperJam)
    }

    // MARK: Alias

    @Test("Il nome viene ripulito dai suffissi tra parentesi quadre e tonde")
    func aliasNomi() {
        let result = ImageCaptureMapping.aliasCandidates(name: "HP ENVY 6000 series [3C4B5A]", uuid: nil)
        #expect(result.names == ["HP ENVY 6000 series [3C4B5A]", "HP ENVY 6000 series"])
        #expect(result.uuid == nil)

        let doppio = ImageCaptureMapping.aliasCandidates(name: "  HP  ENVY Pro 6400 (USB) [ABC] ", uuid: "")
        #expect(doppio.names == ["HP ENVY Pro 6400 (USB) [ABC]", "HP ENVY Pro 6400"])
        #expect(doppio.uuid == nil)
    }

    @Test("Nome senza suffissi: un solo candidato; nome fatto solo di parentesi resta com'è")
    func aliasNomeSemplice() {
        #expect(ImageCaptureMapping.aliasCandidates(name: "Brother MFC", uuid: nil).names == ["Brother MFC"])
        #expect(ImageCaptureMapping.aliasCandidates(name: "[solo]", uuid: nil).names == ["[solo]"])
        #expect(ImageCaptureMapping.aliasCandidates(name: "   ", uuid: nil).names.isEmpty)
    }

    @Test("L'UUID viene normalizzato in minuscolo senza graffe né prefisso urn")
    func aliasUUID() {
        #expect(ImageCaptureMapping.aliasCandidates(name: "X", uuid: " {1234ABCD-0000-1111-2222-333344445555} ").uuid
                == "1234abcd-0000-1111-2222-333344445555")
        #expect(ImageCaptureMapping.aliasCandidates(name: "X", uuid: "urn:uuid:ABCD").uuid == "abcd")
    }

    @Test("La chiave del dispositivo usa l'UUID se c'è, altrimenti il nome")
    func chiaveDispositivo() {
        #expect(ImageCaptureMapping.deviceKey(name: "HP", uuid: "ABC-1") == "ica:ABC-1")
        #expect(ImageCaptureMapping.deviceKey(name: "HP Envy", uuid: nil) == "ica:HP Envy")
        #expect(ImageCaptureMapping.deviceKey(name: "HP Envy", uuid: "  ") == "ica:HP Envy")
        #expect(ImageCaptureMapping.deviceKey(name: nil, uuid: nil) == "ica:scanner")
    }

    // MARK: Risoluzioni

    @Test("Risoluzione più vicina tra le supportate, a parità vince la più alta")
    func risoluzionePiuVicina() {
        #expect(ImageCaptureMapping.nearestResolution(300, supported: [150, 300, 600]) == 300)
        #expect(ImageCaptureMapping.nearestResolution(250, supported: [150, 300, 600]) == 300)
        #expect(ImageCaptureMapping.nearestResolution(225, supported: [150, 300]) == 300)
        #expect(ImageCaptureMapping.nearestResolution(1200, supported: [75, 150, 600]) == 600)
        #expect(ImageCaptureMapping.nearestResolution(300, supported: []) == 300)
        #expect(ImageCaptureMapping.nearestResolution(300, supported: [0, -5]) == 300)
    }

    @Test("Le risoluzioni proposte sono quelle standard supportate più le preferite")
    func sceltaRisoluzioni() {
        let continue_ = Array(50...1200)
        #expect(ImageCaptureMapping.resolutionChoices(supported: continue_, preferred: [])
                == [75, 100, 150, 200, 300, 600, 1200])
        #expect(ImageCaptureMapping.resolutionChoices(supported: [100, 200, 300, 600, 2400], preferred: [240])
                == [100, 200, 240, 300, 600])
        #expect(ImageCaptureMapping.resolutionChoices(supported: [], preferred: []) == [150, 300, 600])
        #expect(ImageCaptureMapping.resolutionChoices(supported: [90, 180, 360], preferred: [])
                == [90, 180, 360])
    }

    // MARK: Unità e pixel

    @Test("Sorgenti dalle unità funzionali, con il piano come ripiego")
    func sorgenti() {
        #expect(ImageCaptureMapping.sources(fromUnitTypes: [0, 3]) == [.flatbed, .feeder])
        #expect(ImageCaptureMapping.sources(fromUnitTypes: [3]) == [.feeder])
        #expect(ImageCaptureMapping.sources(fromUnitTypes: [1, 2]) == [.flatbed])
        #expect(ImageCaptureMapping.sources(fromUnitTypes: []) == [.flatbed])
        #expect(ImageCaptureMapping.unitType(for: .feeder) == 3)
        #expect(ImageCaptureMapping.unitType(for: .flatbed) == 0)
    }

    @Test("Colori in RGB a 8 bit, grigi e bianco e nero in grigi a 8 bit")
    func tipoPixel() {
        #expect(ImageCaptureMapping.pixelSetting(for: .color) == .init(pixelDataTypeRaw: 2, bitDepthRaw: 8))
        #expect(ImageCaptureMapping.pixelSetting(for: .grayscale) == .init(pixelDataTypeRaw: 1, bitDepthRaw: 8))
        #expect(ImageCaptureMapping.pixelSetting(for: .blackAndWhite) == .init(pixelDataTypeRaw: 1, bitDepthRaw: 8))
    }

    // MARK: Area

    @Test("L'area è il formato carta limitato alle dimensioni fisiche")
    func areaLimitata() {
        let a4 = ImageCaptureMapping.scanAreaMillimeters(paper: .a4, physicalWidthMM: 216, physicalHeightMM: 297)
        #expect(a4.width == 210 && a4.height == 297)
        let legale = ImageCaptureMapping.scanAreaMillimeters(paper: .legal, physicalWidthMM: 216, physicalHeightMM: 297)
        #expect(legale.width == 215.9 && legale.height == 297)
        let ignoto = ImageCaptureMapping.scanAreaMillimeters(paper: .a5, physicalWidthMM: nil, physicalHeightMM: 0)
        #expect(ignoto.width == 148 && ignoto.height == 210)
    }

    @Test("Conversioni tra millimetri e unità dello scanner")
    func conversioni() throws {
        let pollici = try #require(ImageCaptureMapping.fromMillimeters(254, unitRaw: 0, resolution: 300))
        #expect(abs(pollici - 10) < 1e-9)
        let cm = try #require(ImageCaptureMapping.fromMillimeters(210, unitRaw: 1, resolution: 300))
        #expect(abs(cm - 21) < 1e-9)
        let punti = try #require(ImageCaptureMapping.fromMillimeters(25.4, unitRaw: 3, resolution: 300))
        #expect(abs(punti - 72) < 1e-9)
        let pixel = try #require(ImageCaptureMapping.fromMillimeters(25.4, unitRaw: 5, resolution: 300))
        #expect(abs(pixel - 300) < 1e-9)
        let ritorno = try #require(ImageCaptureMapping.millimeters(8.5, unitRaw: 0, resolution: 0))
        #expect(abs(ritorno - 215.9) < 1e-9)
        #expect(ImageCaptureMapping.fromMillimeters(10, unitRaw: 5, resolution: 0) == nil)
        #expect(ImageCaptureMapping.millimeters(10, unitRaw: 42, resolution: 300) == nil)
    }

    @Test("Formati che entrano nel piano")
    func formatiNelPiano() {
        #expect(ImageCaptureMapping.paperSizesFitting(widthMM: 216, heightMM: 297) == [.a4, .a5, .letter])
        #expect(ImageCaptureMapping.paperSizesFitting(widthMM: 216, heightMM: 356) == [.a4, .a5, .letter, .legal])
        #expect(ImageCaptureMapping.paperSizesFitting(widthMM: nil, heightMM: 297).isEmpty)
    }

    @Test("Tipo di documento dell'alimentatore dal formato carta")
    func tipoDocumento() {
        #expect(ImageCaptureMapping.documentTypeRaw(for: .a4) == 1)
        #expect(ImageCaptureMapping.documentTypeRaw(for: .letter) == 3)
        #expect(ImageCaptureMapping.documentTypeRaw(for: .legal) == 4)
        #expect(ImageCaptureMapping.documentTypeRaw(for: .a5) == 5)
    }

    // MARK: Formato dei file

    @Test("Il formato del file si riconosce dai primi byte")
    func formatoFile() {
        #expect(ImageCaptureMapping.imageType(of: Data([0xFF, 0xD8, 0xFF, 0xE0, 0x00])) == .jpeg)
        #expect(ImageCaptureMapping.imageType(of: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00])) == .png)
        #expect(ImageCaptureMapping.imageType(of: Data([0x49, 0x49, 0x2A, 0x00, 0x08])) == .tiff)
        #expect(ImageCaptureMapping.imageType(of: Data([0x4D, 0x4D, 0x00, 0x2A])) == .tiff)
        #expect(ImageCaptureMapping.imageType(of: Data("%PDF-1.4".utf8)) == nil)
        #expect(ImageCaptureMapping.imageType(of: Data()) == nil)
    }
}
