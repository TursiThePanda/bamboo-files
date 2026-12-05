# Telefoni Android

Bamboo Files apre come un disco un telefono Android collegato via USB. Include la parte per i telefoni di [Droidmount](<https://github.com/TursiThePanda/droidmount>), quindi oltre a macFUSE non serve installare nient’altro.

## Configurazione

Un Mac non può leggere da solo i file di un telefono Android: Android li condivide tramite MTP, che macOS non comprende. Bamboo Files trasforma il telefono in un disco con l’aiuto di macFUSE, un componente aggiuntivo gratuito che permette alle app di mostrare altri tipi di dischi. Molte app lo usano per unità cloud e di rete.

La prima volta che colleghi un telefono, Bamboo Files propone la configurazione. Puoi aprirla anche da Impostazioni > Generali > Telefoni Android > Configura…

1. Fai clic su Installa macFUSE. Bamboo Files scarica il programma di installazione ufficiale, controlla che lo sviluppatore lo abbia firmato e che Apple lo abbia verificato, e lo apre. Il programma di installazione chiede la tua password una volta.
2. Fai clic su Apri Impostazioni di Sistema. Passa l’elenco a "Per categoria", fai clic su ⓘ accanto a "Estensioni del file system" e attiva macFUSE e macFUSE (local).

Quando entrambi i passaggi mostrano un segno di spunta, collega il telefono. Se fai clic su Non ora, Bamboo Files non propone più la configurazione da solo e funziona come prima, solo senza telefoni.

macFUSE può essere rimosso in qualsiasi momento con il suo programma di disinstallazione, in /Library/Filesystems/macfuse.fs/Contents/Resources.

## Impostazioni

In Impostazioni > Generali > Telefoni Android:

- **Apri i telefoni Android collegati via USB** attiva o disattiva l’intera funzione.
- **Anche quando Bamboo Files è chiuso** mantiene in esecuzione in background un piccolo programma di supporto, Bamboo Phones, così un telefono si apre nel Finder e nelle altre app anche con Bamboo Files chiuso. Si avvia quando esegui il login. macOS lo elenca in Impostazioni di Sistema > Generali > Elementi login ed estensioni, sotto Consenti in background. Con l’interruttore disattivato, i telefoni si aprono solo mentre Bamboo Files è aperto. Funziona solo per la copia di Bamboo Files nella cartella Applicazioni, così una copia aperta dall’immagine disco o da Download non si avvia a ogni login.

Se Droidmount stesso è in esecuzione, Bamboo Files lascia a lui i telefoni.

## Collegare il telefono

1. Collega il telefono e sbloccalo. Android condivide i suoi file solo mentre il telefono è sbloccato.
2. Nella notifica USB del telefono, scegli "Trasferimento file".
3. Il telefono compare sotto Questo Mac nella barra laterale, con un’icona a forma di telefono e un pulsante di espulsione.

Un telefono collegato per il trasferimento file ma non aperto è elencato in grigio. Fai clic su di esso per scoprire perché: macFUSE non è configurato, il telefono è bloccato oppure è stato espulso. Dopo un’espulsione, scollega il telefono e ricollegalo per aprirlo di nuovo.

## Copiare

Copia e sposta file da e verso il telefono come con qualsiasi cartella: trascinali, usa F5 e F6 tra due pannelli, oppure rilasciali sul telefono nella barra laterale. Un telefono conserva solo il contenuto di un file, quindi tag, commenti del Finder e permessi non vengono copiati sul telefono. Le copie dal telefono mantengono la data del file.

La velocità dipende dal telefono e dal cavo. Un cavo USB 2 offre all’incirca da 5 a 20 MB/s.

Se un file non può essere inviato (il telefono si è bloccato, la sua memoria è piena, il cavo si è staccato), non si perde nulla: viene conservata una copia e una notifica lo segnala. Fai clic con il tasto destro sul telefono nella barra laterale e scegli Mostra file non inviati.

## Modifiche fatte sul telefono

Il telefono non avvisa il Mac quando i suoi file cambiano. Bamboo controlla ogni pochi secondi una cartella aperta del telefono, e così rileva le modifiche fatte da questo Mac. Il file system del telefono conserva l’elenco di una cartella dopo averlo letto, quindi una foto scattata con il telefono mentre è collegato potrebbe comparire solo dopo che il telefono è stato ricollegato.

## Espellere

Fai clic sul pulsante di espulsione accanto al telefono, oppure fai clic su di esso con il tasto destro e scegli Espelli. Bamboo non espelle il telefono mentre sta ancora copiando da o verso di esso. Il telefono resta espulso finché non lo scolleghi e lo ricolleghi.
