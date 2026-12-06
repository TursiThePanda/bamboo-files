# Lavorare con i file

## Copiare, spostare e incollare

Copia con ⌘C e incolla con ⌘V. Per spostare invece di copiare, usa ⌥⌘V (Sposta qui) dove incolleresti, oppure prima taglia con ⌘X. Il trascinamento funziona all’interno di Bamboo Files e da e verso altre app. Con due pannelli, F5 copia la selezione nell’altro pannello e F6 la sposta.

Copie e spostamenti entrano in una coda in fondo alla finestra. La coda mostra avanzamento e velocità e ha pulsanti per mettere in pausa e fermare. Viene eseguita un’operazione alla volta, così due copie non si contendono un disco. Copiare sullo stesso disco APFS crea un clone, che è istantaneo e non occupa spazio aggiuntivo.

Quando esiste già un file con lo stesso nome, Bamboo chiede: Sostituisci, Salta o Mantieni entrambi, con una casella per fare lo stesso con i restanti.

## Nuovo, rinomina, duplica

- Nuova cartella: ⇧⌘N. Nuovo file di testo: File > Nuovo file di testo.
- Rinomina: F2, oppure clic destro > Rinomina.
- Duplica: ⇧⌘D.
- Copia percorso: ⌥⌘C copia il percorso completo degli elementi selezionati, o della cartella in cui ti trovi.

## Il Cestino

⌘⌫ sposta la selezione nel Cestino, da cui può essere ripristinata. Su una condivisione di rete senza Cestino, Bamboo prima chiede, perché i file verrebbero eliminati definitivamente.

Il Cestino nella barra laterale lo apre. macOS consente di guardare nel Cestino solo alle app con Accesso completo al disco, quindi Bamboo mostra un pulsante che apre la pagina giusta di Impostazioni di Sistema. Attiva lì Bamboo Files e riapri il Cestino. Svuota il Cestino chiede conferma prima di eliminare qualsiasi cosa.

I file sui server SFTP, FTP e S3 non hanno un Cestino: eliminarli è definitivo, e Bamboo lo dice prima di eliminarli.

## Tag

Bamboo usa i tag del Finder, salvati insieme ai file. I file con tag mostrano dei punti colorati accanto al nome. Clic destro > Tag aggiunge o rimuove un tag. I tag nella barra laterale elencano tutti i file con quel tag. Impostazioni > Tag rinomina i tag e ne cambia i colori.

## Ottieni informazioni

⌘I apre Ottieni informazioni per la selezione: dimensione, date, posizione e permessi: lettura, scrittura ed esecuzione, lo stesso come numero, proprietario, gruppo e blocco. Sui server SFTP e FTP, Ottieni informazioni modifica anche i permessi, se il server lo consente.

## Annulla

Composizione > Annulla (⌘Z) annulla l’ultimo spostamento nel Cestino, cambio di nome, spostamento, copia, duplicato, nuova cartella o nuovo file di testo, come nel Finder. Composizione > Ripeti (⇧⌘Z) lo rifà. Annullare una copia sposta le copie nel Cestino. Le operazioni sui server SFTP, FTP e S3 non si possono annullare, perché un server non ha un Cestino.

## Aprire i file

Invio o un doppio clic apre un file nella sua app predefinita. Clic destro > Apri con sceglie un’altra app. Un file su un server viene prima scaricato; vedi [Server e cartelle di rete](servers.md) per come le modifiche tornano sul server.
