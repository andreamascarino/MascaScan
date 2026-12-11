# Prova del motore Brother sulla MFC-9140CDN

Un solo giro sul Mac di prova (iMac Pro Intel, macOS 15.7.9) raccoglie tutto: scoperta Bonjour,
connessione TCP alla porta 54921, saluto, geometria a 300 e 150 DPI, una scansione dal piano a
150 DPI e l'intero scambio di byte in esadecimale.

## Prima del blocco

1. Accendi la Brother e appoggia un foglio qualsiasi sul **piano** (vetro), lasciando vuoto l'alimentatore.
2. Apri l'ultima esecuzione riuscita del workflow **Release** su GitHub
   (Actions → Release) e scarica l'artifact **MascaScan-dmg** nella cartella Download.
   Non serve aprirlo: se Safari lo decomprime da solo va bene lo stesso.

## Blocco da incollare nel Terminale

```zsh
OUT=~/Desktop/MascaScan-diagnostica-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT" ~/MascaScan-diag
{
echo "== Download"
ls -la ~/Downloads | grep -i masca
for Z in ~/Downloads/MascaScan-dmg*.zip(N); do ditto -x -k "$Z" "${Z%.zip}"; done
DMGS=(~/Downloads/{,*/}MascaScan.dmg(N.om))
echo "== DMG trovati: $DMGS"
DMG=$DMGS[1]
echo "== DMG usato: $DMG"
xattr -dr com.apple.quarantine "$DMG"
MNT=$(mktemp -d /tmp/mascascan.XXXXXX)
hdiutil attach "$DMG" -nobrowse -readonly -mountpoint "$MNT"
echo "== Contenuto del DMG"
ls -la "$MNT" "$MNT/Strumenti"
cp -f "$MNT/Strumenti/mascascan-diag" ~/MascaScan-diag/
hdiutil detach "$MNT"
xattr -dr com.apple.quarantine ~/MascaScan-diag
chmod +x ~/MascaScan-diag/mascascan-diag
ls -la ~/MascaScan-diag
echo "== Prova con scoperta automatica"
~/MascaScan-diag/mascascan-diag --scansiona --uscita "$OUT/bonjour"
CODICE=$?
if [ "$CODICE" = 3 ]; then echo "== Prova con nome host"; ~/MascaScan-diag/mascascan-diag --host BRN30055C4D3DCF.local --scansiona --uscita "$OUT/host"; CODICE=$?; fi
echo "Codice di uscita: $CODICE"
} 2>&1 | tee "$OUT/output.txt"
ditto -c -k --keepParent "$OUT" ~/Desktop/MascaScan-diagnostica.zip
open -R ~/Desktop/MascaScan-diagnostica.zip
```

## Cosa rimandare

- Il file `MascaScan-diagnostica.zip` sulla Scrivania (contiene `output.txt` con quanto stampato e, nella sottocartella, `registro.txt` con lo scambio
  in esadecimale, `riepilogo.txt` e i JPG ricevuti).
- Se lo zip manca, l'output completo del Terminale.

## Codici di uscita

| Codice | Significato |
|---|---|
| 0 | tutto riuscito |
| 1 | qualcosa è fallito: il motivo è nel riepilogo |
| 2 | opzioni errate |
| 3 | nessun Brother trovato via Bonjour: il blocco riprova da solo con `--host BRN30055C4D3DCF.local` |

## Opzioni dello strumento

`mascascan-diag --aiuto` le elenca tutte: `--host`, `--porta`, `--uscita`, `--scansiona`,
`--adf` (scansione dall'alimentatore), `--attesa` (secondi di scoperta Bonjour).
