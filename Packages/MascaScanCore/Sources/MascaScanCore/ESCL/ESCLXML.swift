import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// Nodo di un piccolo albero XML usato per leggere le risposte eSCL.
/// I nomi sono quelli locali, senza prefisso di namespace: i firmware usano prefissi diversi
/// (`scan:`, `pwg:`, `escl:`, nessun prefisso con namespace predefinito, ecc.) per gli stessi elementi.
struct ESCLXMLNode: Sendable, Hashable {
    var name: String
    var text: String
    var children: [ESCLXMLNode]

    /// Testo ripulito da spazi e a capo.
    var value: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Valore intero tollerante: accetta anche `2550.0` e spazi.
    var intValue: Int? {
        let raw = value
        if let int = Int(raw) { return int }
        if let double = Double(raw), double.isFinite { return Int(double.rounded()) }
        return nil
    }

    /// Primo figlio diretto con questo nome locale (senza distinzione tra maiuscole e minuscole).
    func child(_ name: String) -> ESCLXMLNode? {
        children.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Tutti i figli diretti con questo nome locale.
    func children(_ name: String) -> [ESCLXMLNode] {
        children.filter { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Tutti i discendenti (a qualunque profondità) con questo nome locale, in ordine di documento.
    func descendants(_ name: String) -> [ESCLXMLNode] {
        var result: [ESCLXMLNode] = []
        for child in children {
            if child.name.caseInsensitiveCompare(name) == .orderedSame { result.append(child) }
            result.append(contentsOf: child.descendants(name))
        }
        return result
    }

    /// Primo discendente con questo nome locale.
    func firstDescendant(_ name: String) -> ESCLXMLNode? {
        for child in children {
            if child.name.caseInsensitiveCompare(name) == .orderedSame { return child }
            if let found = child.firstDescendant(name) { return found }
        }
        return nil
    }

    /// Testo del primo figlio diretto con quel nome, se non vuoto.
    func childValue(_ name: String) -> String? {
        guard let value = child(name)?.value, !value.isEmpty else { return nil }
        return value
    }
}

enum ESCLXML {
    /// Nome locale: toglie l'eventuale prefisso `prefisso:`.
    static func localName(_ qualified: String) -> String {
        guard let colon = qualified.lastIndex(of: ":") else { return qualified }
        return String(qualified[qualified.index(after: colon)...])
    }

    /// Ripulisce i byte prima del parsing: BOM UTF-8, spazi o a capo prima della dichiarazione XML,
    /// byte nulli finali (alcuni firmware li accodano).
    static func sanitize(_ data: Data) -> Data {
        var bytes = [UInt8](data)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        while let first = bytes.first, first == 0x20 || first == 0x09 || first == 0x0A || first == 0x0D {
            bytes.removeFirst()
        }
        while let last = bytes.last, last == 0x00 || last == 0x20 || last == 0x0A || last == 0x0D || last == 0x09 {
            bytes.removeLast()
        }
        return Data(bytes)
    }

    /// Analizza il documento e restituisce l'elemento radice. Lancia `.protocolViolation` se l'XML
    /// non è analizzabile; `what` descrive il documento nel messaggio d'errore.
    static func parse(_ data: Data, what: String) throws(ScanError) -> ESCLXMLNode {
        let cleaned = sanitize(data)
        guard !cleaned.isEmpty else {
            throw .protocolViolation("\(what): risposta vuota")
        }
        let parser = XMLParser(data: cleaned)
        parser.shouldProcessNamespaces = false
        parser.shouldResolveExternalEntities = false
        let builder = TreeBuilder()
        parser.delegate = builder
        let ok = parser.parse()
        guard ok, let root = builder.root else {
            throw .protocolViolation("\(what): XML non leggibile")
        }
        return root
    }

    /// Protegge il testo da inserire in un documento XML.
    static func escape(_ text: String) -> String {
        var result = ""
        for character in text {
            switch character {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default: result.append(character)
            }
        }
        return result
    }

    /// Costruisce l'albero durante il parsing. Usato solo in modo sincrono dentro `parse`.
    private final class TreeBuilder: NSObject, XMLParserDelegate {
        var stack: [ESCLXMLNode] = []
        var root: ESCLXMLNode?

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            stack.append(ESCLXMLNode(name: ESCLXML.localName(elementName), text: "", children: []))
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard !stack.isEmpty else { return }
            stack[stack.count - 1].text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard !stack.isEmpty, let string = String(data: CDATABlock, encoding: .utf8) else { return }
            stack[stack.count - 1].text += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            guard let node = stack.popLast() else { return }
            if stack.isEmpty {
                root = node
            } else {
                stack[stack.count - 1].children.append(node)
            }
        }
    }
}
