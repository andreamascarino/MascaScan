# MascaScan — Visione

## Scopo
MascaScan è una piccola app macOS nativa per acquisire scansioni da multifunzione di rete e USB.
La installi e funziona subito con quasi tutti gli scanner: niente driver, niente configurazione.

## Utente
Andrea, per uso personale. Niente account Apple Developer: l'app è firmata ad hoc e non è
notarizzata, quindi al primo avvio va aperta con clic destro → Apri (o da Impostazioni di Sistema).

## Esperienza
- Interfaccia in italiano.
- Elenco degli scanner trovati in automatico, un'unica voce per dispositivo fisico: l'app sceglie da sola il protocollo.
- Anteprima della scansione a sinistra, impostazioni a destra.
- Pulsante **Salva** in basso: apre il pannello di salvataggio nativo e scrive JPG o PDF secondo le impostazioni.
- Piano e alimentatore automatico (ADF); PDF anche multipagina.

## Cosa copre
- Scanner di rete che parlano **eSCL / AirScan** (la gran parte dei multifunzione recenti, HP inclusa).
- Multifunzione **Brother** in rete tramite il loro protocollo nativo (porta 54921), anche modelli senza driver macOS recenti come la MFC-9140CDN.
- Tutto ciò che macOS vede già tramite **ImageCaptureCore** (USB con supporto di sistema o driver ICA installati).

## Cosa non copre
- Scanner solo USB che non hanno né supporto di sistema né driver ICA: senza driver non c'è modo di parlarci.
- Protocolli proprietari di altre marche (Canon, Epson, Ricoh, Kyocera e simili) quando non offrono eSCL.
- OCR, modifica delle immagini, invio per e-mail, archiviazione in cloud.
- Distribuzione pubblica, App Store, notarizzazione.

## Principi
- Nessuna dipendenza esterna a runtime: solo framework di sistema.
- Logica nel pacchetto `MascaScanCore`, testabile con server finti senza hardware.
- Ogni prova su dispositivo reale la fa Andrea con un solo blocco di comandi; la modalità diagnostica registra lo scambio di protocollo così un giro basta.
