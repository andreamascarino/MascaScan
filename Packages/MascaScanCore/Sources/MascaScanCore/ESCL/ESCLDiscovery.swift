import Foundation

/// Logica pura della scoperta eSCL: dal record Bonjour (`_uscan._tcp` / `_uscans._tcp`) al dispositivo.
public enum ESCLDiscovery {
    public static let httpServiceType = "_uscan._tcp"
    public static let httpsServiceType = "_uscans._tcp"

    /// Vero se il tipo di servizio è quello HTTPS (`_uscans`).
    public static func usesTLS(serviceType: String) -> Bool {
        serviceType.lowercased().hasPrefix("_uscans")
    }

    /// `escl:http:<nome>` per `_uscan._tcp`, `escl:https:<nome>` per `_uscans._tcp`.
    public static func deviceID(serviceName: String, serviceType: String) -> ScannerID {
        ScannerID("escl:\(usesTLS(serviceType: serviceType) ? "https" : "http"):\(serviceName)")
    }

    public static func device(
        serviceName: String,
        serviceType: String,
        host: String,
        port: Int,
        txt: [String: String]
    ) -> ScannerDevice {
        // Chiavi TXT senza distinzione di maiuscole.
        var fields: [String: String] = [:]
        for (key, value) in txt { fields[key.lowercased()] = value }

        let useTLS = usesTLS(serviceType: serviceType)
        let resolvedPort = port > 0 ? port : (useTLS ? 443 : 80)

        var path = fields["rs"] ?? ""
        while path.hasPrefix("/") { path.removeFirst() }
        while path.hasSuffix("/") { path.removeLast() }
        if path.isEmpty { path = "eSCL" }

        var aliases: Set<String> = [ScannerDevice.nameAlias(serviceName)]
        // Anche il nome senza suffissi tra parentesi («HP ENVY 6000 series [A1B2C3]»): è così che
        // ImageCaptureCore può chiamare lo stesso scanner.
        for candidate in ImageCaptureMapping.aliasCandidates(name: serviceName, uuid: nil).names {
            aliases.insert(ScannerDevice.nameAlias(candidate))
        }
        if let uuid = fields["uuid"], !uuid.trimmingCharacters(in: .whitespaces).isEmpty {
            aliases.insert(ScannerDevice.uuidAlias(uuid))
        }

        var hints = SourceHints()
        if let list = fields["is"] {
            for item in list.split(separator: ",") {
                switch item.trimmingCharacters(in: .whitespaces).lowercased() {
                case "platen": hints.flatbed = true
                case "adf", "feeder": hints.feeder = true
                default: break
                }
            }
        }

        let model = fields["ty"].flatMap { $0.isEmpty ? nil : $0 }
        return ScannerDevice(
            id: deviceID(serviceName: serviceName, serviceType: serviceType),
            name: serviceName,
            model: model,
            protocolKind: .escl,
            endpoint: .network(host: host, port: resolvedPort, useTLS: useTLS, resourcePath: path),
            physicalKey: host,
            hints: hints,
            aliases: aliases
        )
    }
}
