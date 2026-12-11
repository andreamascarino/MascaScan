import Foundation

/// Preferenze ricordate tra un avvio e l'altro: ultime impostazioni di scansione e ultimo scanner scelto.
/// Usa `UserDefaults`; nei test si passa una suite dedicata.
public struct ScanPreferences: @unchecked Sendable {
    // `UserDefaults` è sicuro tra thread anche se non è dichiarato `Sendable`.
    private let defaults: UserDefaults

    static let settingsKey = "impostazioniScansione"
    static let lastScannerKey = "ultimoScanner"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// Impostazioni salvate; quelle predefinite se non c'è nulla o se i dati non sono leggibili.
    public func loadSettings() -> ScanSettings {
        guard let data = defaults.data(forKey: Self.settingsKey),
              let saved = try? JSONDecoder().decode(ScanSettings.self, from: data) else {
            return .default
        }
        // Ripassa dall'init per rimettere la qualità JPEG nei limiti.
        return ScanSettings(
            source: saved.source,
            colorMode: saved.colorMode,
            resolution: saved.resolution > 0 ? saved.resolution : ScanSettings.default.resolution,
            paperSize: saved.paperSize,
            outputFormat: saved.outputFormat,
            jpegQuality: saved.jpegQuality,
            multipagePDF: saved.multipagePDF
        )
    }

    public func saveSettings(_ settings: ScanSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.settingsKey)
    }

    /// Chiave fisica (`physicalKey`) dell'ultimo scanner scelto.
    public var lastScannerKey: String? {
        get {
            guard let key = defaults.string(forKey: Self.lastScannerKey), !key.isEmpty else { return nil }
            return key
        }
        nonmutating set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: Self.lastScannerKey)
            } else {
                defaults.removeObject(forKey: Self.lastScannerKey)
            }
        }
    }

    /// Cancella tutto ciò che è stato ricordato.
    public func reset() {
        defaults.removeObject(forKey: Self.settingsKey)
        defaults.removeObject(forKey: Self.lastScannerKey)
    }
}
