import Foundation

/// Quali protocolli provare.
enum ProtocolloDiag: String, Equatable, Sendable, CaseIterable {
    case escl
    case brother
    case tutti
}

/// Opzioni della riga di comando di `mascascan-diag`.
struct Opzioni: Equatable, Sendable {
    /// Host dello scanner: se presente si salta la scoperta Bonjour.
    var host: String?
    /// Porta TCP: se assente si usa quella annunciata via Bonjour, oppure la 54921 (Brother),
    /// la 80 o la 443 con `--tls` (eSCL).
    var porta: Int?
    /// Protocolli da provare (predefinito: tutti).
    var protocollo: ProtocolloDiag = .tutti
    /// Con `--host`: l'endpoint eSCL è HTTPS (porta predefinita 443).
    var tls = false
    /// Con `--host`: percorso eSCL (campo `rs`); se assente `eSCL`.
    var percorso: String?
    /// Cartella di uscita; se assente `~/Desktop/MascaScan-diagnostica-<data-ora>/`.
    var uscita: String?
    /// Esegue anche una scansione a 150 DPI.
    var scansiona = false
    /// La scansione parte dall'alimentatore invece che dal piano (implica `scansiona`).
    var adf = false
    /// Durata complessiva della scoperta Bonjour, in secondi.
    var attesa: Double = 5
    var aiuto = false
}

/// Errore d'uso della riga di comando (codice di uscita 2).
struct ErroreArgomenti: Error, Equatable {
    var messaggio: String
}

enum Argomenti {
    static let uso = """
    Uso: mascascan-diag [opzioni]

    Raccoglie in un solo giro tutto ciò che serve per capire come risponde lo scanner.
    Senza opzioni cerca via Bonjour gli scanner eSCL/AirScan (_uscan._tcp, _uscans._tcp) e Brother
    (_scanner._tcp) e per ciascuno scrive a schermo e nel registro:
      eSCL     record TXT, ScannerCapabilities e ScannerStatus (XML grezzi salvati), poi la scansione;
      Brother  connessione, saluto, geometria a 300 DPI, poi la scansione.

    Opzioni:
      --protocollo <p>    escl, brother o tutti (predefinito: tutti)
      --host <nome>       salta la scoperta Bonjour e prova direttamente questo host
                          (con "tutti" prova prima eSCL e poi Brother)
      --porta <numero>    porta TCP (predefinita: quella annunciata; senza Bonjour 54921 per Brother,
                          80 per eSCL oppure 443 con --tls)
      --tls               con --host: l'endpoint eSCL è HTTPS
      --percorso <rs>     con --host: percorso eSCL (predefinito: eSCL)
      --uscita <cartella> dove salvare registro e immagini
                          (predefinita: ~/Desktop/MascaScan-diagnostica-<data-ora>/)
      --scansiona         esegue anche una scansione a 150 DPI a colori, salvata come JPG
                          (Brother: escono pagina-N.jpg; eSCL: escl-pagina-N.jpg)
      --adf               la scansione parte dall'alimentatore invece che dal piano (implica --scansiona)
      --attesa <secondi>  durata della scoperta Bonjour (predefinita: 5)
      --aiuto             mostra questo testo

    Codici di uscita: 0 tutto riuscito, 1 qualcosa è fallito, 2 opzioni errate,
    3 nessuno scanner trovato in rete (del protocollo scelto con --protocollo).
    """

    static func analizza(_ argomenti: [String]) throws(ErroreArgomenti) -> Opzioni {
        var opzioni = Opzioni()
        var indice = 0

        func valore(di opzione: String) throws(ErroreArgomenti) -> String {
            indice += 1
            guard indice < argomenti.count, !argomenti[indice].hasPrefix("--") else {
                throw ErroreArgomenti(messaggio: "Manca il valore dopo \(opzione).")
            }
            return argomenti[indice]
        }

        while indice < argomenti.count {
            let argomento = argomenti[indice]
            switch argomento {
            case "--host":
                opzioni.host = try valore(di: argomento)
            case "--porta":
                let testo = try valore(di: argomento)
                guard let porta = Int(testo), (1...65535).contains(porta) else {
                    throw ErroreArgomenti(messaggio: "Porta non valida: \(testo).")
                }
                opzioni.porta = porta
            case "--protocollo":
                let testo = try valore(di: argomento)
                guard let protocollo = ProtocolloDiag(rawValue: testo.lowercased()) else {
                    throw ErroreArgomenti(messaggio: "Protocollo non valido: \(testo) (escl, brother o tutti).")
                }
                opzioni.protocollo = protocollo
            case "--tls":
                opzioni.tls = true
            case "--percorso":
                opzioni.percorso = try valore(di: argomento)
            case "--uscita":
                opzioni.uscita = try valore(di: argomento)
            case "--attesa":
                let testo = try valore(di: argomento)
                guard let secondi = Double(testo), (1...60).contains(secondi) else {
                    throw ErroreArgomenti(messaggio: "Attesa non valida: \(testo) (da 1 a 60 secondi).")
                }
                opzioni.attesa = secondi
            case "--scansiona":
                opzioni.scansiona = true
            case "--adf":
                opzioni.adf = true
                opzioni.scansiona = true
            case "--aiuto", "--help", "-h":
                opzioni.aiuto = true
            default:
                throw ErroreArgomenti(messaggio: "Opzione sconosciuta: \(argomento).")
            }
            indice += 1
        }
        return opzioni
    }
}
