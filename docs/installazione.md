# Installare MascaScan su un Mac

Vale per Mac Apple Silicon e Intel con macOS 14 o successivo. Il DMG è universale (arm64 + x86_64).
L'app ha la sola firma ad hoc e non è notarizzata: macOS la apre senza storie solo se il file non porta
il contrassegno di quarantena, che viene messo a tutto ciò che arriva da browser, posta, AirDrop o chat.

## Passi

1. Scaricare `MascaScan-dmg.zip` dall'ultima esecuzione riuscita del workflow **Release** e aprirlo: dentro c'è `MascaScan.dmg`.
2. Aprire `MascaScan.dmg` e trascinare **MascaScan** sulla cartella **Applicazioni**.
3. Aprire il Terminale e incollare questa riga, che toglie la quarantena all'app copiata:

```
xattr -dr com.apple.quarantine /Applications/MascaScan.app
```

4. Aprire MascaScan da Applicazioni.
5. Alla prima apertura macOS chiede se l'app può **trovare dispositivi sulla rete locale**: rispondere **Consenti**. Senza questo permesso gli scanner di rete non compaiono.

## Se non si vuole usare il Terminale

Saltare il passo 3. Al primo avvio macOS dice che l'app non può essere aperta: chiudere l'avviso, andare in
**Impostazioni di Sistema → Privacy e sicurezza**, scorrere fino a **Sicurezza** e premere **Apri comunque**
accanto a MascaScan, poi confermare con la password. Va fatto una volta sola.
Da macOS 15 il vecchio trucco «clic destro → Apri» non funziona più.

## Controlli se qualcosa non va

- **«MascaScan è danneggiata e non può essere aperta»**: è ancora la quarantena. Ripetere il passo 3.
- **Nessuno scanner nell'elenco**: controllare in **Impostazioni di Sistema → Privacy e sicurezza → Rete locale**
  che MascaScan sia attiva; Mac e scanner devono essere sulla stessa rete (stesso Wi-Fi o stesso router);
  lo scanner deve essere acceso e non in sospensione profonda. Poi premere il pulsante di aggiornamento dell'elenco.
- **Lo scanner compare ma la scansione fallisce**: attivare la modalità diagnostica dell'app, ripetere la scansione
  e conservare il file di registro; oppure usare lo strumento `mascascan-diag` nella cartella `Strumenti` del DMG
  (vedi [prova-escl.md](prova-escl.md)).
- Sulle stampanti HP la scansione di rete si può disattivare dalla pagina web della stampante
  (**Rete → AirPrint** oppure **Impostazioni → Sicurezza → Impostazioni amministratore**): AirPrint/AirScan
  deve restare attivo.

## Cosa fa la release per rendere possibile tutto questo

- Build Release universale, verificata con `lipo -archs` (devono esserci `arm64` e `x86_64`).
- Firma ad hoc con `codesign --sign -`: su Apple Silicon il codice senza alcuna firma non parte.
- Nessuna notarizzazione: per questo serve il passo 3 oppure «Apri comunque».
