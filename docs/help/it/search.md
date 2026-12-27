# Ricerca

⌘F, o la lente d’ingrandimento alla fine del percorso, trasforma la barra del percorso in un campo di ricerca. Digita parte di un nome. Bamboo cerca nella cartella in cui ti trovi e in tutte le cartelle al suo interno, ignorando maiuscole e accenti, e aggiorna i risultati mentre digiti.

Sui dischi del tuo Mac la ricerca usa l’indice di Spotlight ed è istantanea. Le cartelle che Spotlight non ha indicizzato (condivisioni di rete, cartelle nascoste, dischi esclusi dall’indice) le esplora Bamboo da solo, il che richiede più tempo.

Esc o la ✕ nel campo riporta alla cartella. Anche Indietro torna alla cartella in cui hai cercato.

## Sui server (SFTP, FTP, S3)

Su un server SFTP, FTP o S3 niente è indicizzato, quindi Bamboo interroga il server. Scrivere nel campo di ricerca filtra solo la cartella in cui sei, mentre scrivi. Invio, o il pulsante Cerca anche nelle sottocartelle, cerca anche nelle cartelle sottostanti; i risultati compaiono man mano che arrivano, con la cartella in cui si trovano, e una barra sotto l’elenco mostra l’avanzamento e Annulla (Esc fa lo stesso).

Perché una ricerca non duri all’infinito né sommerga il server, si ferma a questi limiti: cartelle fino a 12 livelli di profondità, 5.000 cartelle, 2.000 risultati e 3 minuti. Su S3 non ci sono cartelle da percorrere: Bamboo legge l’elenco dei file pagina per pagina (1.000 file ciascuna) e si ferma dopo 200 pagine. Quando una ricerca si ferma a un limite o una cartella non si è potuta leggere, la riga sotto l’elenco dice Incompleta e perché, e Continua riprende da dove si era fermata. Le cartelle non leggibili vengono saltate e contate.

Un server FTP viene cercato tramite una seconda connessione, così la cartella che stai sfogliando resta utilizzabile. Se il server non ne consente una seconda, Bamboo chiede se la ricerca può usare quella del pannello; il pannello e i suoi trasferimenti aspettano allora la fine della ricerca.

Su S3 ogni 1.000 file elencati è una richiesta, e con l’archiviazione a pagamento le richieste costano un po’. La ricerca in un intero bucket viene quindi chiesta prima; è più economico aprire prima una cartella del bucket e cercare lì.

I telefoni (MTP) non hanno la ricerca.

## Ricerche salvate

Il + accanto alla lente nel campo di ricerca (Salva ricerca) tiene la ricerca nella barra laterale. Bamboo chiede un nome e propone il testo e la cartella come punto di partenza. La ricerca compare nella sezione Ricerche della barra laterale e un clic la ripete nella stessa cartella. Si salvano solo il testo e la cartella, quindi i risultati vengono sempre contati di nuovo. Una ricerca su un server ricorda l’indirizzo della cartella (protocollo, utente, host, porta e percorso), mai una password o una chiave. Un clic si collega prima al server, apre la cartella e avvia subito la ricerca; se la connessione fallisce, l’errore appare come all’apertura normale della cartella e nessuna ricerca parte. Lo stesso testo nella stessa cartella su due server sono due ricerche.

Con il clic destro su una ricerca salvata trovi Apri in una nuova scheda, Rinomina e Rimuovi dalle ricerche; trascina per riordinare. Quando la cartella non è disponibile, per esempio un disco scollegato, la ricerca appare attenuata. La sezione compare dopo che hai salvato una ricerca e si può nascondere in Impostazioni > Barra laterale.
