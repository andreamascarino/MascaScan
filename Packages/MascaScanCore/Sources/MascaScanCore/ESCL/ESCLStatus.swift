import Foundation

/// Stato generale dello scanner (`pwg:State`).
public enum ESCLScannerState: Sendable, Hashable {
    case idle
    case processing
    case testing
    case stopped
    case down
    case other(String)

    init(_ raw: String) {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "idle": self = .idle
        case "processing": self = .processing
        case "testing": self = .testing
        case "stopped": self = .stopped
        case "down": self = .down
        default: self = .other(raw)
        }
    }

    /// Lo scanner sta lavorando o si sta preparando (riscaldamento): conviene aspettare.
    public var isBusy: Bool { self == .processing || self == .testing }
}

/// Stato dell'alimentatore (`scan:AdfState`).
public enum ESCLAdfState: Sendable, Hashable {
    case empty
    case loaded
    case processing
    case jam
    case doorOpen
    case hatchOpen
    case mispick
    case multipickDetected
    case duplexPageTooShort
    case duplexPageTooLong
    case inputTrayFailed
    case inputTrayOverloaded
    case other(String)

    init(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var key = trimmed.lowercased()
        if key.hasPrefix("scanneradf") { key.removeFirst("scanneradf".count) }
        switch key {
        case "empty": self = .empty
        case "loaded": self = .loaded
        case "processing": self = .processing
        case "jam": self = .jam
        case "dooropen": self = .doorOpen
        case "hatchopen": self = .hatchOpen
        case "mispick": self = .mispick
        case "multipickdetected": self = .multipickDetected
        case "duplexpagetooshort": self = .duplexPageTooShort
        case "duplexpagetoolong": self = .duplexPageTooLong
        case "inputtrayfailed": self = .inputTrayFailed
        case "inputtrayoverloaded": self = .inputTrayOverloaded
        default: self = .other(trimmed)
        }
    }

    /// Errore da dare all'utente prima di avviare una scansione dall'alimentatore, se lo stato la impedisce.
    public var blockingError: ScanError? {
        switch self {
        case .empty: .feederEmpty
        case .jam, .mispick, .multipickDetected: .paperJam
        case .doorOpen, .hatchOpen: .coverOpen
        default: nil
        }
    }

    /// Errore che spiega un'interruzione durante o dopo la scansione dall'alimentatore.
    /// Comprende anche gli stati che prima della scansione non bloccano.
    public var failureError: ScanError? {
        switch self {
        case .empty: .feederEmpty
        case .jam, .mispick, .multipickDetected, .duplexPageTooShort, .duplexPageTooLong, .inputTrayFailed: .paperJam
        case .doorOpen, .hatchOpen: .coverOpen
        case .inputTrayOverloaded: .unsupportedSetting("ci sono troppi fogli nell'alimentatore: togline qualcuno e riprova")
        default: nil
        }
    }
}

/// Un lavoro elencato in `scan:Jobs`.
public struct ESCLJobInfo: Sendable, Hashable {
    public var jobURI: String?
    public var jobUUID: String?
    public var jobState: String?
    public var jobStateReasons: [String]
    public var imagesCompleted: Int?
    public var imagesToTransfer: Int?

    public init(
        jobURI: String? = nil,
        jobUUID: String? = nil,
        jobState: String? = nil,
        jobStateReasons: [String] = [],
        imagesCompleted: Int? = nil,
        imagesToTransfer: Int? = nil
    ) {
        self.jobURI = jobURI
        self.jobUUID = jobUUID
        self.jobState = jobState
        self.jobStateReasons = jobStateReasons
        self.imagesCompleted = imagesCompleted
        self.imagesToTransfer = imagesToTransfer
    }
}

/// Contenuto di `scan:ScannerStatus`.
public struct ESCLStatus: Sendable, Hashable {
    public var version: String?
    public var state: ESCLScannerState
    public var adfState: ESCLAdfState?
    public var jobs: [ESCLJobInfo]

    public init(version: String? = nil, state: ESCLScannerState, adfState: ESCLAdfState? = nil, jobs: [ESCLJobInfo] = []) {
        self.version = version
        self.state = state
        self.adfState = adfState
        self.jobs = jobs
    }

    /// Analizza la risposta a `GET ScannerStatus`. XML non leggibile o senza `State` → `.protocolViolation`.
    public init(xml data: Data) throws(ScanError) {
        let root = try ESCLXML.parse(data, what: "stato dello scanner")
        let status = root.name.caseInsensitiveCompare("ScannerStatus") == .orderedSame
            ? root : (root.firstDescendant("ScannerStatus") ?? root)
        guard let state = status.childValue("State") ?? status.firstDescendant("State")?.value, !state.isEmpty else {
            throw .protocolViolation("stato dello scanner: manca l'elemento State")
        }
        self.version = status.childValue("Version")
        self.state = ESCLScannerState(state)
        if let adf = status.childValue("AdfState") ?? status.firstDescendant("AdfState")?.value, !adf.isEmpty {
            self.adfState = ESCLAdfState(adf)
        } else {
            self.adfState = nil
        }
        self.jobs = status.descendants("JobInfo").map { info in
            ESCLJobInfo(
                jobURI: info.childValue("JobUri") ?? info.childValue("JobURI"),
                jobUUID: info.childValue("JobUuid") ?? info.childValue("JobUUID"),
                jobState: info.childValue("JobState"),
                jobStateReasons: info.descendants("JobStateReason").map(\.value).filter { !$0.isEmpty },
                imagesCompleted: info.child("ImagesCompleted")?.intValue,
                imagesToTransfer: info.child("ImagesToTransfer")?.intValue
            )
        }
    }
}
