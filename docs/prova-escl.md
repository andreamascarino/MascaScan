# Diagnosi di uno scanner eSCL/AirScan (HP Envy di modello ignoto)

`mascascan-diag` senza opzioni fa tutto in un solo giro: cerca via Bonjour gli scanner `_uscan._tcp`,
`_uscans._tcp` e `_scanner._tcp`, e per ogni scanner eSCL scrive record TXT completo, `ScannerCapabilities` e
`ScannerStatus` (anche gli XML grezzi), poi esegue una scansione a 150 DPI a colori dal piano. Tutto lo scambio HTTP
finisce nel registro: se qualcosa non va, basta questo giro per correggere da remoto.

Mac di destinazione: Apple Silicon (arm64). Scanner: HP Envy di modello ignoto, in rete locale.

## Prima del blocco

1. Accendi lo scanner, collegato alla stessa rete del Mac, e appoggia un foglio sul vetro.
2. Monta il volume `MascaScan` (il DMG): lo strumento sta in `Strumenti`. In alternativa basta che sia già in `~/MascaScan-diag/`.
3. Al primo avvio macOS può chiedere il permesso per la rete locale: consentilo.

## Blocco da incollare nel Terminale

```zsh
OUT=~/Desktop/MascaScan-diagnostica-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT" ~/MascaScan-diag
{
if [ -f /Volumes/MascaScan/Strumenti/mascascan-diag ]; then cp -f /Volumes/MascaScan/Strumenti/mascascan-diag ~/MascaScan-diag/; fi
xattr -dr com.apple.quarantine ~/MascaScan-diag
chmod +x ~/MascaScan-diag/mascascan-diag
ls -la ~/MascaScan-diag
~/MascaScan-diag/mascascan-diag --scansiona --uscita "$OUT/diagnostica"
echo "Codice di uscita: $?"
} 2>&1 | tee ~/Desktop/MascaScan-output.txt
cp ~/Desktop/MascaScan-output.txt "$OUT/output.txt"
ditto -c -k --keepParent "$OUT" ~/Desktop/MascaScan-diagnostica-escl.zip
echo "Zip pronto: $HOME/Desktop/MascaScan-diagnostica-escl.zip"
open -R ~/Desktop/MascaScan-diagnostica-escl.zip
```

## Cosa rimandare

Il file `MascaScan-diagnostica-escl.zip` sulla Scrivania: contiene `output.txt`, `registro.txt` (scambio HTTP completo),
`riepilogo.txt`, gli XML `capabilities-*.xml` e `status-*.xml` e le pagine `escl-pagina-N.jpg`.
Se lo zip manca, rimanda l'output del Terminale.

## Codici di uscita

| Codice | Significato |
|---|---|
| 0 | tutto riuscito |
| 1 | qualcosa è fallito: il motivo è nel riepilogo |
| 2 | opzioni errate |
| 3 | nessuno scanner trovato in rete |

Se la scoperta non trova nulla: `mascascan-diag --protocollo escl --host <nome>.local --scansiona` (con `--tls` per HTTPS,
`--porta` e `--percorso` se servono). `mascascan-diag --aiuto` elenca tutte le opzioni.
