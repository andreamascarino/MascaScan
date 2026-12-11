import Foundation
import MascaScanCore
#if canImport(Network)
import Network
#endif

/// Scrive una riga su stdout senza passare dal buffer di `print`, così l'output arriva subito
/// anche quando è incanalato in `tee`.
func stampaRiga(_ testo: String) {
    FileHandle.standardOutput.write(Data((testo + "\n").utf8))
}

@main
enum Principale {
    static func main() async {
        let opzioni: Opzioni
        do {
            opzioni = try Argomenti.analizza(Array(CommandLine.arguments.dropFirst()))
        } catch {
            stampaRiga("ERRORE: \(error.messaggio)")
            stampaRiga("")
            stampaRiga(Argomenti.uso)
            exit(2)
        }
        if opzioni.aiuto {
            stampaRiga(Argomenti.uso)
            exit(0)
        }
        #if canImport(Network)
        let trasporto = HTTPClient(connector: NetworkByteStreamConnector(receiveTimeout: .seconds(300)))
        let diagnosi = Diagnosi(opzioni: opzioni, connettore: NetworkByteStreamConnector(), trasporto: trasporto, stampa: stampaRiga)
        exit(await diagnosi.esegui())
        #else
        stampaRiga("mascascan-diag funziona solo su macOS: qui mancano Bonjour e Network.framework.")
        exit(1)
        #endif
    }
}
