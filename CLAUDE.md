# MascaScan — istruzioni per Claude Code

Tutto in italiano: codice commentato, documenti, commit, messaggi, prompt.
Fonti di verità: [VISION.md](VISION.md) (cosa e perché), [ROADMAP.md](ROADMAP.md) (sprint e stato), questo file (come).

## Stack (deciso, non cambiarlo)
- Swift 6 (language mode 6), SwiftUI, macOS 14+, binario universale arm64 + x86_64.
- Tre motori dietro un'unica interfaccia `ScanEngine`, scoperta unificata (un solo elenco, una voce per dispositivo fisico); priorità **eSCL → Brother nativo → ImageCaptureCore**:
  1. client eSCL/AirScan nostro (HTTP + XML, Bonjour `_uscan._tcp`, `_uscans._tcp`);
  2. client del protocollo di rete Brother nostro (TCP 54921, Bonjour `_scanner._tcp`), dalla documentazione open source del protocollo (github.com/grk/brother-escl, ricavata da una MFC-9340CDW gemella; brother-scand). **Verificare le licenze prima di riusare codice; nel dubbio reimplementare dalla descrizione.**
  3. ImageCaptureCore per ciò che macOS vede già (USB, driver ICA).
- Output: JPG con ImageIO, PDF con PDFKit (`PageExporter`). Nessuna dipendenza esterna a runtime.
- Niente App Sandbox, firma ad hoc, nessuna notarizzazione.
- Progetto Xcode generato con XcodeGen da `project.yml`; `.xcodeproj` e `App/Info.plist` sono generati e non si committano.
- Logica nel pacchetto SwiftPM `Packages/MascaScanCore`, separato dall'app. Modelli e client di protocollo non dipendono da framework solo Apple dove evitabile: il pacchetto compila e passa i test anche su Linux. Il codice solo Apple va dietro `#if canImport(...)`.
- Info.plist: `NSLocalNetworkUsageDescription` in italiano, `NSBonjourServices` con `_uscan._tcp`, `_uscans._tcp`, `_scanner._tcp`.

## Struttura
```
App/                         app SwiftUI (AppModel, Views)
Packages/MascaScanCore/      logica e test
  Sources/MascaScanCore/
    Models/                  ScannerDevice, ScanSettings, ScannedPage, ScanError
    Engine/ScanEngine.swift  interfaccia comune
    Brother/                 BrotherProtocol, BrotherClient, BrotherScanEngine (TCP 54921)
    HTTP/                    HTTPMessage (HTTPTransport), HTTPClient (HTTP/1.1 sopra ByteStream, niente URLSession)
    ESCL/                    ESCLCapabilities, ESCLStatus, ESCLScanRequest, ESCLClient, ESCLScanEngine, ESCLDiscovery, BonjourESCLBrowser
    ImageCapture/            ImageCaptureScanEngine (solo macOS), ImageCaptureMapping (logica pura)
    Settings/                ScanPreferences
    Discovery/               UnifiedDiscovery (unione per physicalKey e alias, priorità, ripiego automatico)
    Diagnostics/             DiagnosticLog (hex dump dello scambio)
    Mock/                    MockScanEngine, TestPattern
    Output/                  PageExporter, ColorConversion (solo macOS)
    Transport/               ByteStream, ByteReader, ScriptedByteStream (server finto), NetworkByteStream
  Sources/mascascan-diag/    strumento diagnostico da Terminale (nel DMG in Strumenti/)
docs/prova-brother.md        blocco unico per la prova sulla MFC-9140CDN
docs/prova-escl.md           blocco unico per la diagnosi di uno scanner eSCL
docs/installazione.md        installazione su Mac (quarantena, Gatekeeper, rete locale)
docs/icona/AppIcon.svg       sorgente dell'icona (le PNG in App/Assets.xcassets/AppIcon.appiconset derivano da qui)
project.yml                  XcodeGen
.github/workflows/           ci.yml, release.yml
.claude/                     agenti e permessi
```

## Dati verificati sullo scanner di prova
- Brother **MFC-9140CDN** in rete via Ethernet. Mac di prova: iMac Pro Intel, macOS 15.7.9.
- Non annuncia eSCL. Annuncia `_scanner._tcp` su `BRN30055C4D3DCF.local` porta **54921**, TXT `button=T feeder=T flatbed=T`.
- Alla connessione TCP sulla 54921 risponde `+OK 200`.
- Brother non pubblica più driver macOS per questo modello.
- Prova reale dell'11/12/2026 con `mascascan-diag` (piano, 150 DPI): **riuscita**. Fatti verificati:
  - Bonjour: istanza «Brother MFC-9140CDN», TXT `txtvers=1 ty=Brother MFC-9140CDN mfg=Brother mdl=MFC-9140CDN button=T feeder=T flatbed=T`, `adminurl=http://BRN30055C4D3DCF.local./`.
  - Geometria identica alla MFC-9340CDW: `300,300,2,209,2480,291,3437,` e `150,150,2,209,1240,291,1718,` (piano 209 × 291 mm). La risposta alla query arriva dopo circa 2,5 s.
  - Record dati di tipo `0x64`, intestazione `64 07 00 <pagina u16 LE> 84 <righe u32 LE> <lunghezza u16 LE>`; la pagina parte da 1. Fine pagina `82 07 00 01 00 84 00 00 00 00`, fine lavoro `80`.
  - A4 a 150 DPI: regione 1232 × 1718, ricevute 1717 righe, JPEG a colori di circa 1 MB in 8 s.
  - App provata da Andrea l'11/12/2026: piano e alimentatore funzionano (ADF: due fogli per scansione, pagine accodate).
  - Con l'alimentatore vuoto la query dichiara sorgente `2` (piano) anche se si voleva l'ADF: lo scanner sceglie da solo. Con `y2 = 0` il JPEG dichiara 11000 righe anche dal piano; valgono le righe del contatore.
  - Orientamento dei fogli: nell'alimentatore lato stampato verso l'alto, sul vetro verso il basso. Pagine quasi bianche con testo speculare = foglio al contrario, non un difetto del software.
  - Ancora da verificare: codici di stato d'errore (inceppamento, coperchio), saluto da occupato.
- Secondo scanner: HP Envy di modello ignoto su un Mac Apple Silicon. **Nessuna prova possibile prima dell'installazione**: tutto ciò che riguarda eSCL è verificato solo con il server finto.

## eSCL: scelte da ricordare
- Fixture di capabilities ricostruite a mano sul formato dei dump pubblici (HP ENVY 6000 solo piano, ENVY Pro 6400 con ADF, Kyocera, Epson, Canon): non sono dump letterali.
- Ordine degli elementi di `ScanSettings` uguale a quello di sane-airscan (letto per i fatti, nessun codice copiato): Version, ScanRegions, InputSource, ColorMode, DocumentFormat, DocumentFormatExt, XResolution, YResolution, Duplex. Dopo un 409/400 si riprova una volta con la richiesta minima.
- Dal piano si chiede UNA sola pagina e poi si cancella il job; dall'alimentatore si continua fino a 404/410. Un 503 su NextDocument significa «sto ancora lavorando».
- Della `Location` del job si usa solo il percorso; host, porta e TLS restano quelli in uso.
- Con il JPEG il bianco e nero si chiede come `Grayscale8`: la conversione la fa l'app.
- TLS verso lo scanner: qualsiasi certificato è accettato e la versione minima è TLS 1.0 (dispositivo della rete locale scelto dall'utente, nessuna credenziale inviata).
- Ripiego automatico in `UnifiedDiscovery.scan(_:settings:)`: passa al collegamento successivo solo per `.unreachable`, `.timeout`, `.protocolViolation`, `.unsupportedSetting`, `.deviceNotFound`, `.noEngineAvailable`, `.io`, e solo se non è ancora arrivata una pagina.
- ImageCaptureCore non si può esercitare in CI: la CI ne garantisce solo la compilazione.

## Vincoli di ambiente
- Le sessioni girano su Linux in cloud: non compilano SwiftUI e non raggiungono gli scanner.
- Il pacchetto si prova anche in locale con Docker: `dockerd &` poi
  `docker run --rm -v "$PWD/Packages/MascaScanCore:/pkg" -w /pkg swift:6.1 swift test --build-path /tmp/b`.
- **La compilazione vera è la CI** (GitHub Actions, runner `macos-15`, Xcode 16.4 fissato). Dopo ogni push leggere l'esito e correggere finché è verde. **Niente è finito con la CI rossa.**
- Prove su dispositivo reale: solo Andrea. Gli si prepara **un solo blocco** da incollare nel Terminale (zsh) o il DMG con passi esatti, e si chiede l'output. **Nei blocchi zsh niente righe di commento con `#`.**

## Comandi
| Cosa | Comando |
|---|---|
| Test pacchetto | `swift test --package-path Packages/MascaScanCore` |
| Generare il progetto (Mac) | `xcodegen generate` |
| Build app (Mac) | `xcodebuild build -project MascaScan.xcodeproj -scheme MascaScan -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO` |
| Esiti CI | `gh api 'repos/andreamascarino/MascaScan/actions/runs?per_page=5'` |
| Log di un job | `gh api repos/andreamascarino/MascaScan/actions/jobs/<id>/logs` |
| Avviare la release | `gh api -X POST repos/andreamascarino/MascaScan/actions/workflows/release.yml/dispatches -f ref=main` |
| Scaricare il DMG | `gh api repos/andreamascarino/MascaScan/actions/runs/<id>/artifacts` → `archive_download_url` |

## Convenzioni di codice
- Concorrenza Swift 6 completa: tipi `Sendable`, attori per lo stato condiviso, `@MainActor` per l'interfaccia.
- Errori: sempre `ScanError` (typed throws dove possibile), messaggi in italiano.
- I motori di rete parlano con il trasporto attraverso un'astrazione, così i test usano un server finto in memoria.
- Test con Swift Testing (`import Testing`), nomi dei test in italiano.
- Ogni motore registra lo scambio nel `DiagnosticLog` quando la modalità diagnostica è attiva.

## Progetti con coordinatore
Ruoli definiti in `.claude/agents/`:
- **coordinatore** (fable, ripiego opus): unico interlocutore di Andrea. Legge VISION, ROADMAP e questo file, divide lo sprint in filoni indipendenti, decide quante regie attivare e le fa lavorare in parallelo, integra, controlla la CI, dà il debrief.
- **regia** (fable, ripiego opus): prende un filone, lo scompone in task con specifica chiusa (file toccati, interfacce, test attesi), li affida ai coder in parallelo, verifica i risultati, riferisce solo al coordinatore.
- **coder** (sonnet; opus solo per i task più difficili, su decisione della regia): implementa il task, esegue i test, riferisce alla regia. Non avvia altri agenti.

Regole:
- Filoni paralleli su file diversi; se due filoni toccano lo stesso file, il coordinatore stabilisce prima l'interfaccia comune.
- Ogni regia lavora su un proprio branch `sprintN/<filone>`; il coordinatore integra su `main`.
- Nessuno dichiara finito un lavoro con test rossi o CI rossa.
- Il coordinatore si ferma solo per: prova su dispositivo reale, decisione irreversibile, sprint chiuso.
- Debrief a ogni fermata: commit (hash e titolo) e stato CI/release con link; deviazioni e decisioni autonome; cosa serve da Andrea in un solo blocco; rischi e punti aperti; aggiornamenti a CLAUDE.md e ROADMAP.md; consumo (modelli per ruolo, regie attivate, compattazioni).
- Ogni prompt di sprint inizia con `/rename [MASCASCAN] Sprint N — titolo` e il brief ripete lo stesso tag nella prima riga.

## Budget e contesto
- Leggere solo i file che servono; per i log CI estrarre le righe `error:` invece di leggere tutto.
- Le regie passano ai coder specifiche brevi e chiuse, non la conversazione.
- I coder riferiscono in poche righe: file cambiati, test eseguiti con esito, dubbi.
- Opus per i coder solo quando il task è davvero difficile (parsing di protocollo binario ambiguo, concorrenza delicata).

## Istruzioni per la compattazione
Quando il contesto viene compattato, conservare sempre:
- sprint in corso e filoni attivi con il loro stato e branch;
- ultimo commit su `main` e stato dell'ultima CI;
- decisioni prese in autonomia e deviazioni dal brief, da riportare nel debrief;
- cosa si sta aspettando da Andrea;
- dati verificati sugli scanner emersi dalle prove.
Si possono scartare: log CI completi, output dei test passati, diff già integrati.
