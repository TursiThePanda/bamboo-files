# Problemi e risposte

## macOS dice che Bamboo Files non può essere aperto

Bamboo Files non è firmato con un certificato sviluppatore Apple a pagamento, quindi macOS lo blocca la prima volta. Apri Impostazioni di Sistema > Privacy e sicurezza, scorri fino al messaggio su Bamboo Files e fai clic su Apri comunque. Serve solo una volta; gli aggiornamenti si aprono senza questo passaggio.

## macOS continua a chiedere se Bamboo Files può aprire una cartella

macOS protegge Scrivania, Documenti, Download, iCloud Drive e le altre unità cloud, i dischi di rete e i dischi esterni. Senza Accesso completo al disco, chiede il permesso la prima volta che Bamboo Files apre ciascuno di essi. Per rispondere una volta per tutti, apri Impostazioni > Generali > Accesso ai file e fai clic su Attiva…, oppure vai in Impostazioni di Sistema > Privacy e sicurezza > Accesso completo al disco e attiva Bamboo Files. macOS potrebbe chiederti di riaprire Bamboo Files.

Con l’accesso completo al disco Bamboo Files può aprire tutto ciò che c’è nel tuo account, quindi attivalo solo se ti fidi di Bamboo Files. L’app è firmata con un proprio certificato, non con uno a pagamento di Apple. macOS la riconosce da quello: l’accesso resta attivo dopo un aggiornamento e un altro programma che si spaccia per Bamboo Files non lo ottiene.

Il permesso resta quando Bamboo Files si aggiorna. Bamboo Files lo propone una volta, al primo avvio.

## Il Cestino sembra vuoto o dice che serve l’accesso

macOS mostra il Cestino solo alle app con Accesso completo al disco. Attivalo come descritto sopra e riapri il Cestino.

## Una condivisione di rete non si riconnette

Controlla che "Connetti all’avvio di Bamboo e riconnetti dopo lo stop o un cambio di rete" sia attivato per il server (clic destro sul server nella barra laterale > Modifica…). Bamboo si riconnette solo mentre è aperto. Se il server è sulla rete di casa e tu sei fuori, prima deve essere connessa una VPN.

## SFTP chiede la password ogni volta

Bamboo usa ssh del Mac. Configura una chiave (`ssh-keygen`, poi `ssh-copy-id user@host`) e ssh eseguirà il login senza password, sia in Bamboo sia nel Terminale. Una password salvata nella finestra di connessione viene conservata nel portachiavi.

## FTPS rifiuta il certificato

Il Mac non considera attendibile un NAS o un router con un proprio certificato. Modifica il server e seleziona "Accetta un certificato autofirmato". Fallo solo per i tuoi dispositivi.

## "Mostra nel Finder" in un’altra app apre ancora il Finder

Dopo aver attivato "Apri “Mostra nel Finder” in Bamboo Files", chiudi e riapri l’altra app. Le app leggono l’impostazione all’avvio.

## Altro

Segnalalo su <https://github.com/TursiThePanda/bamboo-files/issues> indicando cosa hai fatto, cosa è successo e la versione che trovi in Bamboo Files > Informazioni su Bamboo Files.
