# Lavorare con i file

## Copiare, spostare e incollare

Copia con ⌘C e incolla con ⌘V. Per spostare invece di copiare, usa ⌥⌘V (Sposta qui) dove incolleresti, oppure prima taglia con ⌘X. Il trascinamento funziona all’interno di Bamboo Files e da e verso altre app. Con due pannelli, F5 copia la selezione nell’altro pannello e F6 la sposta.

Copie e spostamenti entrano in una coda in fondo alla finestra. La coda mostra avanzamento e velocità e ha pulsanti per mettere in pausa e fermare. Viene eseguita un’operazione alla volta, così due copie non si contendono un disco; solo aprire e salvare un file su un server non la attende. Una copia riceve il suo nome quando è completa; fino ad allora è un file nascosto. Copiare sullo stesso disco APFS crea un clone, che è istantaneo e non occupa spazio aggiuntivo.

Quando esiste già un elemento con lo stesso nome, Bamboo chiede: **Sostituisci**, **Salta** o **Mantieni entrambi**. Se due cartelle hanno lo stesso nome, viene offerto anche **Unisci**: mantiene ciò che è solo nella cartella esistente, mentre Sostituisci mette nel Cestino l’intera cartella esistente. Salta compare quando si copiano più elementi, anche dentro l’unica cartella che unisci. La finestra mostra i due elementi affiancati: anteprima, dimensione e data di ciascuno, con il più recente e il più grande segnati (su un server, ciò che dà il suo elenco). **Applica a tutti** fa lo stesso per il resto dell’operazione; le cartelle che non si possono unire vengono sempre richieste di nuovo. Anche un Sostituisci scelto dove c’è il Cestino viene richiesto di nuovo quando l’operazione arriva in un posto senza Cestino; lo stesso vale per *Sostituisci solo i più vecchi* qui sotto. Il menu **Per tutti** imposta invece una regola per ogni conflitto: *Chiedi ogni volta*, *Sostituisci solo i più vecchi* o *Salta gli identici* (stessa dimensione e data). La regola in vigore viene mostrata la volta dopo, e *Chiedi ogni volta* la toglie. Su un server o una condivisione senza Cestino, Sostituisci elimina l’elemento esistente per sempre e non si può annullare; la finestra lo dice, e Invio significa allora Mantieni entrambi. Esc annulla sempre.

Quando un file dentro una cartella non può essere copiato, la copia di quella cartella si ferma e Bamboo rimuove ciò che ha scritto, così non resta una cartella copiata a metà. Uno spostamento non elimina mai l’originale prima che sia arrivata l’intera copia.

Una cartella da un server fa eccezione: un elemento che il server rifiuta (un link che non porta da nessuna parte, un file che non puoi leggere) viene tralasciato e indicato alla fine, e il resto viene copiato. In uno spostamento quell’elemento resta sul server.

Tieni un elemento trascinato per circa un secondo sopra una cartella: la cartella si apre e puoi rilasciare l’elemento più all’interno, come nel Finder.

## Selezionare

Fai clic su un elemento per selezionarlo. ⇧-clic seleziona tutto fino a quell’elemento, ⌘-clic aggiunge o toglie un elemento, ⌘A seleziona tutto. Puoi anche trascinare un rettangolo: nella vista Icone parti da uno spazio vuoto, nella vista Dettagli parti da un punto qualsiasi di una riga, tranne l’icona o il nome. Un trascinamento che parte dall’icona o dal nome sposta i file.

## Nuovo, rinomina, duplica

- Nuova cartella: ⇧⌘N. Nuovo file di testo: File > Nuovo file di testo.
- Rinomina: F2, oppure clic destro > Rinomina. Se il nuovo nome togliesse o cambiasse l’estensione (stary.zip in zprava), Bamboo chiede come il Finder: mantenere l’estensione (Invio), usare il nuovo nome o Annulla (Esc). Non chiede per le cartelle né se cambiano solo maiuscole e minuscole dell’estensione.
- Duplica: ⌘D.
- Nuova cartella con la selezione: ⌃⌘N crea una cartella accanto agli elementi selezionati e li sposta al suo interno.
- Copia percorso: ⌥⌘C copia il percorso completo degli elementi selezionati, o della cartella in cui ti trovi.

## Rinominare molti file insieme

Seleziona più elementi e premi F2 (File > Rinomina 3 elementi…). ⇧F2 apre la stessa finestra anche per un solo elemento. Si apre una finestra con i passaggi in alto e, sotto, una tabella con ogni nome vecchio e nuovo. La parte del nome che cambia è colorata.

Aggiungi tutti i passaggi che ti servono. Vengono eseguiti dall’alto e puoi spostarli su e giù:

- **Trova e sostituisci**: con o senza distinzione tra maiuscole e minuscole. Con Espressione regolare attiva, `$1` nella sostituzione indica il primo gruppo tra parentesi.
- **Numero**: da dove iniziare, quanto aggiungere ogni volta, quante cifre, e se il numero va prima del nome, dopo o al suo posto. I numeri seguono l’ordinamento della cartella.
- **Data**: il giorno in cui è stata scattata una foto, oppure la data di modifica o di creazione del file, in uno di quattro formati.
- **Maiuscole e minuscole**.
- **Aggiungi testo** all’inizio o alla fine.

Sotto i passaggi, **Regole** conserva i passaggi con un nome: *Salva i passaggi come…* salva i passaggi attuali, una regola salvata nell’elenco rimette i suoi passaggi, e *Rinomina regola* ed *Elimina regola* modificano l’elenco. Salvare con un nome già usato chiede prima di sostituire i passaggi, ed Elimina regola chiede a sua volta. Le regole restano solo su questo Mac.

L’estensione non viene toccata, a meno che tu non attivi Cambia anche le estensioni. Un nome che non si può usare è rosso, con il motivo accanto: un nome vuoto, un nome che due elementi avrebbero in comune, un nome che esiste già nella cartella. Rinomina resta disattivato finché tutti i nomi non sono a posto.

L’intera rinomina è un solo passaggio per Composizione > Annulla. Funziona nelle cartelle su questo Mac e sui dischi montati, non sui server SFTP, FTP e S3 né sui telefoni, e nemmeno in Recenti, nei tag o nei risultati di ricerca.

## Ruotare le immagini

Clic destro su una o più immagini > Ruota a sinistra o Ruota a destra le gira senza aprire il visore. Come nel visore, cambia solo la direzione salvata nel file e l’immagine non viene ricompressa. I comandi sono offerti per i file JPEG, HEIC, PNG, TIFF e Photoshop. Un solo ⌘Z annulla tutte le immagini ruotate insieme. Se un’immagine non si può ruotare, un messaggio la nomina.

## Convertire le immagini

Clic destro su una o più immagini > Converti immagine… apre una finestra con il formato (JPEG, HEIC o PNG), la qualità, la dimensione (originale, 640, 1280, 2560 pixel o un lato più lungo a tua scelta) e Rimuovi i metadati (EXIF, GPS), disattivato in partenza. Ogni risultato è un nuovo file accanto all’originale, con un nome come «photo 2.jpg»; l’originale non cambia mai. Le immagini animate e a più pagine (GIF, APNG, pagine TIFF) e le foto RAW vengono saltate, e la coda lo segnala. Le immagini sono lette e scritte dal decodificatore isolato, non dall’app stessa.

## Il Cestino

⌘⌫ sposta la selezione nel Cestino, da cui può essere ripristinata. Su una condivisione di rete senza Cestino, Bamboo prima chiede, perché i file verrebbero eliminati definitivamente. Dove un’eliminazione non si può annullare, la domanda ha Annulla come scelta predefinita: sia Invio sia Esc annullano.

Il Cestino nella barra laterale lo apre. macOS consente di guardare nel Cestino solo alle app con Accesso completo al disco, quindi Bamboo mostra un pulsante che apre la pagina giusta di Impostazioni di Sistema. Attiva lì Bamboo Files e riapri il Cestino. Svuota il Cestino chiede conferma prima di eliminare qualsiasi cosa. Svuota anche il Cestino degli altri dischi collegati, e lo dice nella domanda. Un disco che impiega più di due secondi a rispondere, per esempio perché deve avviarsi, viene saltato; svuota di nuovo il Cestino quando è pronto.

I file sui server SFTP, FTP e S3 non hanno un Cestino: eliminarli è definitivo, e Bamboo lo dice prima di eliminarli.

## Tag

Bamboo usa i tag del Finder, salvati insieme ai file. I file con tag mostrano dei punti colorati accanto al nome. Clic destro > Tag aggiunge o rimuove un tag. I tag nella barra laterale elencano tutti i file con quel tag. Impostazioni > Tag rinomina i tag e ne cambia i colori.

## Ottieni informazioni

⌘I (e Ottieni informazioni nel menu File e nel menu contestuale) mostra [l’ispettore](inspector.md) accanto ai file, sul file o sulla cartella selezionati. Premuto di nuovo, nasconde l’ispettore. Ha dimensione, date, posizione, provenienza e permessi: lettura, scrittura ed esecuzione, lo stesso come numero, proprietario, gruppo e blocco. Senza selezione mostra la cartella corrente. Sui server SFTP e FTP l’ispettore modifica anche i permessi, se il server lo consente. Finché è visibile, la voce si chiama Nascondi informazioni.

## Annulla

Composizione > Annulla (⌘Z) annulla l’ultimo spostamento nel Cestino, cambio di nome, spostamento, copia, duplicato, nuova cartella o nuovo file di testo, come nel Finder. Lo stesso vale per la rinomina di molti file, per i permessi modificati e per un’immagine ruotata nel visore. Composizione > Ripeti (⇧⌘Z) lo rifà. Annullare una copia sposta le copie nel Cestino. Le operazioni sui server SFTP, FTP e S3 non si possono annullare, perché un server non ha un Cestino.

## Aprire i file

Invio o un doppio clic apre un file nella sua app predefinita. Clic destro > Apri con sceglie un’altra app. Le immagini si aprono nel visore di Bamboo Files; vedi [Immagini](pictures.md). Un file su un server viene prima scaricato; vedi [Server e cartelle di rete](servers.md) per come le modifiche tornano sul server.

## Mappa dello spazio

Fai clic con il tasto destro su una cartella, un disco o un preferito e scegli **Mostra mappa dello spazio** (o lo stesso comando nel menu File) per vedere cosa occupa spazio. Ogni elemento della cartella è una scheda: più è grande la scheda, più spazio occupa sul disco, la più grande in alto a sinistra. La scheda di una cartella ha un’intestazione con nome e dimensione e mostra cosa contiene; aprila per andare più a fondo. I primi sette elementi hanno ciascuno un colore, lo stesso dell’elenco accanto alla mappa; il resto è grigio. La mappa si riempie mentre Bamboo conta; il pulsante Interrompi nell’intestazione della finestra ferma il conteggio in anticipo e conserva quanto trovato, **Scansiona di nuovo** ricomincia.

Passa il mouse su un pezzo per vedere in un fumetto nome, posizione, dimensione e quota; si illumina anche la sua riga nell’elenco, e viceversa. Fai clic su una cartella per aprirla e su un file per vedere percorso e dimensione sotto la mappa, allo stesso modo sulla mappa e nell’elenco. Il pulsante Su, Esc o un passo del percorso sopra la mappa tornano indietro. Una scheda **Elementi più piccoli** rappresenta molti elementi troppo piccoli da disegnare. Fai clic con il tasto destro su qualsiasi cosa, anche sull’intestazione di una scheda, per **Mostra nella cartella di inclusione**, **Mostra nel Finder** e **Sposta nel Cestino**. Lo spostamento nel Cestino si annulla con Modifica > Annulla, e la mappa ricalcola le dimensioni senza una nuova scansione.

Accanto alla mappa c’è un elenco degli elementi più grandi della cartella mostrata, con dimensione e quota. Mostra gli stessi elementi della mappa ed è pensato per VoiceOver: ogni riga dice nome, tipo, dimensione e quota, e l’azione Apri entra in una cartella.

Il totale può differire da quello del Finder. Bamboo somma ciò che i file occupano sul disco. Su un disco APFS i cloni (copie che condividono i dati) e le istantanee possono essere contati due volte, e un file con più nomi è contato una volta. Considera i numeri una buona guida su dove è andato lo spazio, non un bilancio esatto.

Alcune cartelle non si possono leggere senza **Accesso completo al disco**. Senza, la mappa dice quante sono rimaste chiuse e offre un pulsante che apre Impostazioni di Sistema; attiva lì Bamboo Files e scansiona di nuovo. Bamboo Files non può attivarlo da solo. Se è già attivo, alcune cartelle di sistema restano chiuse comunque, perché macOS le protegge da ogni app. La mappa lo dice e non richiede l’accesso; è normale, e l’avviso si può chiudere.
