import Foundation
import Testing
@testable import MascaScanCore

@Suite("Preferenze di scansione")
struct ScanPreferencesTests {
    /// Esegue il test con una suite UserDefaults dedicata, ripulita alla fine.
    private func withSuite(_ body: (UserDefaults, ScanPreferences) throws -> Void) throws {
        let name = "it.mascascan.test.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        try body(defaults, ScanPreferences(defaults: defaults))
    }

    @Test("Senza dati salvati tornano le impostazioni predefinite e nessuno scanner")
    func defaultsWhenEmpty() throws {
        try withSuite { _, preferences in
            #expect(preferences.loadSettings() == .default)
            #expect(preferences.lastScannerKey == nil)
        }
    }

    @Test("Le impostazioni salvate si ritrovano identiche")
    func roundTrip() throws {
        try withSuite { defaults, preferences in
            let settings = ScanSettings(
                source: .feeder, colorMode: .blackAndWhite, resolution: 600, paperSize: .legal,
                outputFormat: .jpeg, jpegQuality: 0.5, multipagePDF: false
            )
            preferences.saveSettings(settings)
            #expect(preferences.loadSettings() == settings)
            // Un'altra istanza sulla stessa suite legge gli stessi dati.
            #expect(ScanPreferences(defaults: defaults).loadSettings() == settings)
        }
    }

    @Test("Dati illeggibili: si torna alle impostazioni predefinite")
    func corruptedData() throws {
        try withSuite { defaults, preferences in
            defaults.set(Data("non è JSON".utf8), forKey: ScanPreferences.settingsKey)
            #expect(preferences.loadSettings() == .default)
        }
    }

    @Test("Valori fuori scala vengono corretti al caricamento")
    func outOfRangeValues() throws {
        try withSuite { defaults, preferences in
            let json = #"{"source":"flatbed","colorMode":"grayscale","resolution":0,"paperSize":"a4","outputFormat":"pdf","jpegQuality":7,"multipagePDF":true}"#
            defaults.set(Data(json.utf8), forKey: ScanPreferences.settingsKey)
            let loaded = preferences.loadSettings()
            #expect(loaded.jpegQuality == 1)
            #expect(loaded.resolution == ScanSettings.default.resolution)
            #expect(loaded.colorMode == .grayscale)
        }
    }

    @Test("Ultimo scanner: salvataggio, lettura e cancellazione")
    func lastScanner() throws {
        try withSuite { _, preferences in
            preferences.lastScannerKey = "brn30055c4d3dcf"
            #expect(preferences.lastScannerKey == "brn30055c4d3dcf")
            preferences.lastScannerKey = nil
            #expect(preferences.lastScannerKey == nil)
            preferences.lastScannerKey = ""
            #expect(preferences.lastScannerKey == nil)
        }
    }

    @Test("reset cancella impostazioni e scanner")
    func reset() throws {
        try withSuite { _, preferences in
            preferences.saveSettings(ScanSettings(resolution: 150))
            preferences.lastScannerKey = "scanner"
            preferences.reset()
            #expect(preferences.loadSettings() == .default)
            #expect(preferences.lastScannerKey == nil)
        }
    }
}
