import Foundation

/// Protocollo con cui un motore parla con lo scanner.
/// L'ordine dei casi è anche l'ordine di priorità: eSCL, poi Brother nativo, poi ImageCaptureCore.
public enum ScannerProtocolKind: String, Sendable, Codable, CaseIterable, Comparable {
    case escl
    case brother
    case imageCapture

    /// Valore più basso = motore preferito.
    public var priority: Int {
        switch self {
        case .escl: 0
        case .brother: 1
        case .imageCapture: 2
        }
    }

    public var displayName: String {
        switch self {
        case .escl: "eSCL / AirScan"
        case .brother: "Brother (rete)"
        case .imageCapture: "Image Capture"
        }
    }

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.priority < rhs.priority }
}

/// Identificatore stabile di un dispositivo così come lo vede un singolo motore.
public struct ScannerID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }
}

/// Dove si trova lo scanner.
public enum ScannerEndpoint: Hashable, Sendable {
    /// Scanner di rete. `resourcePath` serve a eSCL (campo TXT `rs`).
    case network(host: String, port: Int, useTLS: Bool, resourcePath: String?)
    /// Dispositivo gestito dal sistema (ImageCaptureCore), identificato dal suo UUID/nome.
    case local(identifier: String)
}

/// Indizi sulle sorgenti disponibili ricavati dalla scoperta (per esempio TXT `flatbed=T feeder=T`).
public struct SourceHints: Hashable, Sendable {
    public var flatbed: Bool?
    public var feeder: Bool?
    public var button: Bool?
    public init(flatbed: Bool? = nil, feeder: Bool? = nil, button: Bool? = nil) {
        self.flatbed = flatbed
        self.feeder = feeder
        self.button = button
    }
}

/// Uno scanner visto da un motore.
public struct ScannerDevice: Identifiable, Hashable, Sendable {
    public let id: ScannerID
    public var name: String
    public var model: String?
    public var protocolKind: ScannerProtocolKind
    public var endpoint: ScannerEndpoint
    /// Chiave del dispositivo fisico: è la stessa per motori diversi che vedono la stessa macchina,
    /// così la scoperta unificata mostra una sola voce.
    public var physicalKey: String
    public var hints: SourceHints
    /// Altri identificatori con cui lo stesso dispositivo può essere riconosciuto da motori diversi
    /// (per esempio `name:…` o `uuid:…`). Due dispositivi con un alias in comune sono lo stesso scanner.
    public var aliases: Set<String>

    public init(
        id: ScannerID,
        name: String,
        model: String? = nil,
        protocolKind: ScannerProtocolKind,
        endpoint: ScannerEndpoint,
        physicalKey: String? = nil,
        hints: SourceHints = SourceHints(),
        aliases: Set<String> = []
    ) {
        self.aliases = aliases
        self.id = id
        self.name = name
        self.model = model
        self.protocolKind = protocolKind
        self.endpoint = endpoint
        self.hints = hints
        if let physicalKey {
            self.physicalKey = Self.normalizeKey(physicalKey)
        } else {
            switch endpoint {
            case let .network(host, _, _, _): self.physicalKey = Self.normalizeKey(host)
            case let .local(identifier): self.physicalKey = Self.normalizeKey(identifier)
            }
        }
    }

    /// Alias basato sul nome: minuscolo, senza spazi ai bordi, spazi multipli compressi.
    public static func nameAlias(_ name: String) -> String {
        let parts = name.lowercased().split(whereSeparator: { $0.isWhitespace })
        return "name:" + parts.joined(separator: " ")
    }

    /// Alias basato sull'UUID del dispositivo (minuscolo).
    public static func uuidAlias(_ uuid: String) -> String {
        "uuid:" + uuid.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Normalizza un nome host o identificatore: minuscolo, senza punto finale e senza suffisso `.local`.
    public static func normalizeKey(_ raw: String) -> String {
        var key = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while key.hasSuffix(".") { key.removeLast() }
        if key.hasSuffix(".local") { key.removeLast(".local".count) }
        return key
    }
}
