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

## Sprint 2 — Motore eSCL + scoperta unificata ⏳
- Client eSCL/AirScan (HTTP + XML, Bonjour `_uscan._tcp` e `_uscans._tcp`) con server finto.
- Scoperta unificata reale su tutti i motori, priorità eSCL → Brother → ImageCaptureCore.
- Prova reale sulla HP Envy quando Andrea la ha sotto mano.

## Sprint 3 — ImageCaptureCore, ADF multipagina, gestione errori ⏳
- Motore ImageCaptureCore per USB e driver ICA.
- ADF multipagina su tutti i motori.
- Messaggi di errore chiari (carta inceppata, alimentatore vuoto, scanner occupato, rete assente).

## Sprint 4 — Collaudo e DMG finale ⏳
- Collaudo completo sugli scanner disponibili.
- `MascaScan.dmg` finale da release.yml.
