# Server e cartelle di rete

## Connettersi

File > Connessione al server… (⌘K), o Connessione al server… nella sezione Server della barra laterale, apre la finestra di connessione. Scegli il protocollo, compila il server e il resto, e fai clic su Connetti. Con "Salva in Server nella barra laterale" selezionato, il server resta nella barra laterale e un clic lo riconnette. Un nuovo server viene salvato quando la connessione è riuscita. In Server si può incollare un indirizzo intero, come smb://nas/photos; Bamboo Files ne mette le parti nei campi giusti. Nome, icona e gruppo sono sotto Altre opzioni. Fai clic con il tasto destro su un server salvato per modificarlo, rinominarlo nella barra laterale o rimuoverlo.

Le password vengono conservate nel tuo portachiavi login, mai in un file.

Se cambi l’host o il protocollo di un server salvato, Bamboo non invia la vecchia password al nuovo indirizzo: la dimentica e ne chiede una nuova alla connessione successiva (oppure la inserisci nella finestra di modifica).

Puoi anche digitare un indirizzo nella barra del percorso (⌘L): `smb://nas.local/share`, `nfs://server/export`, `https://dav.example.com/files`, `sftp://user@host/folder`, `ftp://host/folder`, `s3://ACCESSKEY@endpoint/bucket`. Per un server non ancora salvato, si apre la finestra di connessione già compilata.

I server della tua rete locale che si annunciano (SMB, NFS, WebDAV, SFTP) compaiono da soli nella sezione In questa rete, sotto Server. Un clic su uno di essi lo connette; macOS chiede il login e la condivisione dove serve. Le condivisioni connesse dal Finder o da un’altra app restano in Server finché non vengono disconnesse; per conservarle, fai clic con il tasto destro e scegli Aggiungi ai server….

## Icona, colore e gruppi

Nella finestra di connessione, **Icona** sceglie un simbolo e un colore per il server; «Predefinito in base al protocollo» mantiene il simbolo del protocollo. Quando esiste un gruppo, **Gruppo** vi inserisce il server. Le stesse scelte sono in Impostazioni > Server, dove puoi anche creare, rinominare, comprimere ed eliminare i gruppi, e nella barra laterale: clic con il tasto destro su un server > Sposta nel gruppo; clic con il tasto destro su un gruppo > Rinomina o Elimina gruppo….

## SMB, NFS e WebDAV

Vengono montati come fa Connessione al server del Finder: la condivisione compare in /Volumes e qualsiasi app può usarla.

"Connetti all’avvio di Bamboo e riconnetti dopo lo stop o un cambio di rete" mantiene montata la condivisione mentre Bamboo Files è aperto. Quando il Mac esce dallo stop o cambia rete, Bamboo attende la rete e monta di nuovo la condivisione. La barra laterale mostra se un server è connesso, in connessione o non raggiungibile. Se il server rifiuta il nome o la password, Bamboo non riprova da solo, perché molti server bloccano un account dopo diversi accessi errati. Collegati a mano o modifica il server e tutto riprende.

WebDAV usa HTTPS. Per un NAS domestico o un server di test nella rete locale che non supporta HTTPS, attiva «HTTP semplice, senza TLS (solo server di test sulla rete locale)» nella finestra di connessione, oppure scrivi nella barra del percorso un indirizzo che inizia con `http://` o `webdav://` (`https://` e `davs://` lo lasciano disattivato). Con HTTP semplice i file viaggiano senza crittografia, e con l’accesso Basic anche la password: usalo solo su una rete di cui ti fidi. L’opzione è disattivata per impostazione predefinita e non viene mantenuta quando cambi protocollo. Se il server non richiede l’accesso, lascia vuoto il nome utente: Bamboo si collega come ospite. Un server che richiede l’accesso lo segnala e tu inserisci nome utente e password.

## SFTP

Bamboo usa ssh del Mac, quindi funziona come `ssh` nel Terminale: le tue chiavi in ~/.ssh, l’agente ssh, gli alias di ~/.ssh/config (Host, User, Port, ProxyJump) e known_hosts. Il server può essere un alias di ~/.ssh/config. Una cartella vuota apre la tua cartella Inizio sul server.

Quando ssh ha bisogno di una password o della passphrase di una chiave, Bamboo mostra una sua finestra di dialogo. Una domanda che arriva dal server stesso (per esempio un codice monouso) ha come titolo il nome del server, così sai che la risposta va lì. La prima volta che ti connetti a un server, Bamboo mostra l’impronta della sua chiave e chiede se considerarlo attendibile, come fa ssh.

## FTP e FTPS

Scegli la cifratura nella finestra di connessione: nessuna, TLS esplicito (porta 21) o TLS implicito (porta 990). Senza TLS, FTP invia la password e i file senza cifratura. Lascia vuoto il nome utente per l’FTP anonimo.

"Accetta un certificato autofirmato" è per un tuo dispositivo sulla rete locale, come un NAS o un router con un proprio certificato. Senza questa opzione, un certificato che il Mac non considera attendibile viene rifiutato.

Alla prima connessione Bamboo Files mostra l’impronta SHA-256 del certificato. Confrontala con quella mostrata dal tuo dispositivo, poi fai clic su Connetti. Bamboo Files ricorda quel certificato e rifiuta la connessione se il server ne presenta un altro. Se il dispositivo ha davvero un nuovo certificato, modifica il server e disattiva e riattiva l’opzione.

## S3

Amazon S3 e server compatibili: MinIO, RustFS, Garage, Ceph, Backblaze B2, Wasabi e altri. Inserisci l’endpoint come server (`s3.amazonaws.com` per Amazon), la chiave di accesso e la chiave segreta, e la regione se il tuo provider la richiede. Lascia vuoto il bucket per vedere tutti i bucket.

Al livello principale, Nuova cartella crea un bucket. Bamboo ne chiede prima il nome, perché S3 non può rinominare un bucket. I file grandi vengono caricati in parti. La classe di archiviazione per i nuovi file si sceglie per ogni server, sotto Altre opzioni nella finestra di connessione.

## Lavorare con i file del server

SFTP, FTP e S3 vengono esplorati da Bamboo stesso, quindi le altre app non li vedono come dischi. In Bamboo funzionano come qualsiasi cartella: copia, incolla e trascina file in entrata e in uscita, rinomina, crea cartelle, elimina. I trasferimenti passano per la stessa coda delle copie locali, con avanzamento, pausa e arresto.

L’eliminazione su un server è definitiva; Bamboo chiede prima.

Aprire un file lo scarica prima in una copia locale. Quando lo salvi nell’app in cui l’hai modificato, Bamboo lo rimanda al server. Se nel frattempo qualcuno ha modificato il file sul server, Bamboo chiede se caricare la tua versione. Impostazioni > Server disattiva questa funzione. Se le modifiche non arrivano al server prima che tu esca, la tua versione resta su questo Mac e Bamboo propone di caricarla al prossimo avvio. Bamboo conserva fino a circa 1 GB di queste copie e rimuove quelle usate meno di recente, mai una con modifiche che non sono sul server.

I file scaricati da un server ricevono lo stesso contrassegno di quarantena dei download di Safari, quindi macOS controlla un’app o uno script prima che venga eseguito.
