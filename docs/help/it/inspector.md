# L’ispettore

⌥⌘P mostra il pannello di anteprima a destra nella finestra. In alto c’è un’anteprima del file selezionato. Sotto c’è l’ispettore: ciò che Bamboo Files sa del file, diviso in sezioni. Fai clic sul titolo di una sezione per comprimerla; Bamboo Files ricorda quali hai compresso.

Ogni modifica che fai qui (permessi, gruppo, Bloccato, Nascosto, Nascondi estensione) è un solo passaggio per Composizione > Annulla (⌘Z).

## Generali

La cartella in cui si trova il file, la sua dimensione con il numero esatto di byte, le date, quando è stato aperto l’ultima volta e i suoi tag. Due opzioni: **Nascondi estensione** nasconde la parte del nome dopo il punto, e **Nascosto** nasconde il file stesso (⇧⌘. mostra i file nascosti).

Per una cartella, Bamboo Files conta ciò che contiene: il numero di elementi e quanto spazio occupano. Una cartella grande richiede un po’ di tempo e il numero cresce durante il conteggio.

Per un file arrivato da internet o da Mail, **Provenienza** mostra l’indirizzo da cui è stato scaricato e la pagina che lo collegava, e quale app l’ha salvato e quando (Safari, Mail, Bamboo Files…), come Ottieni informazioni nel Finder. È solo mostrata, mai modificata, e un file senza questi contrassegni non ha la riga.

Con più elementi selezionati l’ispettore mostra quanti sono, la dimensione totale (le cartelle sono contate) e la cartella in cui si trovano.

## Apri con

L’app che apre il file. Scegline un’altra per aprire il file con essa, o per farne l’app di tutti i file di questo tipo.

## Permessi

Lettura, scrittura ed esecuzione per proprietario, gruppo e tutti, come caselle da spuntare. Lo stesso come numero: digita 644 e premi Invio. Il gruppo si sceglie tra i gruppi di cui fai parte. **Bloccato** protegge il file dalle modifiche e dal Cestino. Per cambiare il proprietario serve un amministratore, quindi Bamboo Files lo mostra soltanto.

Sui server SFTP e FTP si possono modificare anche i permessi, se il server lo consente.

## Dettagli per tipo di file

- Un’immagine: le dimensioni in pixel, la fotocamera e l’obiettivo, l’esposizione, l’apertura e gli ISO, quando è stata scattata e il luogo. Fai clic sul luogo per aprirlo in Mappe.
- Un video o un brano: durata, dimensioni dell’immagine, codec, bit rate, titolo, artista e album.
- Un PDF: pagine, titolo, autore e se ha una password.
- Un’app: versione, il macOS richiesto e i processori su cui funziona.
- Un file di testo: righe, parole, codifica e fine riga.

I file su un server mostrano solo Generali e Permessi.

## Checksum

Un checksum è l’impronta di un file. Spesso un sito web ne pubblica uno accanto a un download, così puoi verificare che il file sia arrivato intero.

1. Scegli l’algoritmo indicato dal sito web: SHA-256, SHA-512, SHA-1 o MD5.
2. Fai clic su Calcola. Un file grande richiede un po’ di tempo; Interrompi ferma il calcolo.
3. Incolla il checksum del sito web nel campo sotto il risultato. Bamboo Files dice se i due coincidono.

Copia mette il risultato negli appunti. MD5 e SHA-1 sono vecchi: se coincidono, il file non è danneggiato, ma non è detto che nessuno lo abbia modificato di proposito. Usa SHA-256 quando il sito web lo fornisce.

## Time Machine

Quando Time Machine esegue il backup di questo Mac, l’ispettore elenca le versioni precedenti del file o della cartella selezionati. Il disco di backup deve essere collegato e Bamboo Files ha bisogno dell’Accesso completo al disco (vedi [Problemi e risposte](troubleshooting.md)).

Fai clic su Mostra versioni. Ogni versione ha la sua data e la sua dimensione, e quella uguale al file com’è adesso è contrassegnata con Uguale a ora. Ogni versione ha tre piccoli pulsanti; tieni il puntatore su uno di essi per vederne il nome:

- **Apri** mostra quella versione senza modificare nulla.
- **Ripristina come copia accanto al file** mette lì la versione precedente, con un nuovo nome.
- **Sostituisci** mette la versione precedente al posto del file, dopo aver chiesto conferma. Il file che c’era va nel Cestino.

Entrambe le operazioni si possono annullare con ⌘Z. Il ripristino di una cartella grande richiede un po’ di tempo; Interrompi lo ferma e rimuove ciò che è stato scritto fino a quel momento.

Clic destro su un file o una cartella di questo Mac > Mostra versioni precedenti apre il pannello di anteprima su di esso, con questa sezione aperta, ed elenca subito le versioni.
