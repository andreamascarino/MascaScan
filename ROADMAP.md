# MascaScan — Roadmap

Stato: ✅ chiuso · 🔄 in corso · ⏳ da fare

## Sprint 0 — Bootstrap e coordinatore ✅
- Sistema ad agenti in `.claude/` (coordinatore, regia, coder) e permessi.
- VISION.md, ROADMAP.md, CLAUDE.md.
- `MascaScanCore`: `ScanEngine`, scoperta unificata, modelli, errori tipizzati, `MockScanEngine`, registro diagnostico, esportazione JPG/PDF, test.
- Scheletro dell'app SwiftUI collegato al mock.
- `ci.yml` verde, un giro di `release.yml` riuscito (DMG universale x86_64 + arm64, firma ad hoc).

## Sprint 1 — Motore Brother nativo + interfaccia completa ✅
- Client del protocollo di rete Brother (TCP 54921, Bonjour `_scanner._tcp`) in Swift, con server finto per i test.
- Interfaccia completa con salvataggio JPG/PDF.
- Strumento diagnostico che registra lo scambio di protocollo in un file di testo.
- Prova reale sulla Brother MFC-9140CDN (iMac Pro Intel, macOS 15.7.9): ✅ riuscita l'11/12/2026, piano e alimentatore, confermata da Andrea nell'app.

Filoni (branch):
- ✅ integrato (PR 2): codec del protocollo, `BrotherClient`, trasporto Network.framework, `BrotherScanEngine` con Bonjour, server finto.
- ✅ integrato (PR 1): app collegata ai motori veri, conversione colore, preferenze, modalità diagnostica, salvataggio.
- ✅ integrato: eseguibile `mascascan-diag` per la prova da Terminale, incluso nel DMG.
- ✅ aggiunta dopo lo sprint: tasto «Salva e invia» (salva, poi apre una nuova email con i file allegati).

## Sprint 2 — Motore eSCL affidabile senza prove dal vero + ripiego ImageCaptureCore 🔄
Vincolo: l'app verrà installata su un Mac Apple Silicon con una HP Envy di modello ignoto, senza alcuna prova preventiva sullo scanner.
- ✅ Client HTTP/1.1 nostro sopra `ByteStream` (Content-Length, chunked, corpo fino a chiusura, TLS con certificato autofirmato), senza URLSession.
- ✅ Client e motore eSCL/AirScan con server finto: capabilities in stile HP Envy (solo piano e con alimentatore), `ResolutionRange`, namespace diversi, 503 con nuovi tentativi, fine documenti con 404/410, `Location` anomale, reindirizzamento HTTP → HTTPS, richiesta minima dopo un 409, stati dell'alimentatore, annullamento con DELETE del job.
- ✅ Scoperta Bonjour `_uscan._tcp` + `_uscans._tcp`; una voce per dispositivo fisico (chiave host più alias di nome e UUID).
- ✅ Ripiego automatico: HTTP → HTTPS → Brother → ImageCaptureCore, solo per errori di collegamento o di protocollo e solo prima della prima pagina.
- ✅ Motore ImageCaptureCore (anticipato dallo Sprint 3) per ciò che macOS vede già: USB e scanner di rete gestiti dal sistema.
- ✅ `mascascan-diag` esteso a eSCL, blocco di prova in `docs/prova-escl.md`, guida in `docs/installazione.md`.
- ⏳ Verifica dal vero sulla HP Envy: possibile solo dopo l'installazione. Restano ipotesi l'ordine degli elementi di `ScanSettings` accettato dal firmware, le misure reali del piano, i tempi delle risposte 503 e tutto il motore ImageCaptureCore, che nessun test automatico può esercitare.

## Sprint 3 — ADF multipagina su tutti i motori, gestione errori ⏳
- Verifica dal vero del motore ImageCaptureCore (USB e driver ICA).
- ADF fronte-retro su eSCL.
- Messaggi di errore chiari (carta inceppata, alimentatore vuoto, scanner occupato, rete assente) rifiniti sui casi reali.

## Sprint 4 — Collaudo e DMG finale ⏳
- Collaudo completo sugli scanner disponibili.
- `MascaScan.dmg` finale da release.yml.
