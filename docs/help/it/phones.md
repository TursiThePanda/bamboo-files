# Telefoni Android

Bamboo Files apre un telefono Android collegato via USB. Un Mac non può leggere da solo i file di un telefono Android: Android li condivide tramite MTP, che macOS non comprende. Bamboo Files apre il telefono in uno di questi due modi:

- **In Bamboo Files.** Bamboo comunica direttamente con il telefono. Non serve installare nient’altro, ma solo Bamboo Files vede il telefono; il Finder e le altre app no.
- **Come disco.** Il telefono diventa un disco come una chiavetta USB, visibile anche al Finder e alle altre app. Per questo serve macFUSE, un componente aggiuntivo gratuito che permette alle app di mostrare altri tipi di dischi. A questo scopo Bamboo Files include la parte per i telefoni di [Droidmount](<https://github.com/TursiThePanda/droidmount>). Se Droidmount stesso è in esecuzione, Bamboo Files lascia a lui il disco.

Un telefono può essere usato da una sola app alla volta. Quando il telefono può aprirsi come disco, il disco ha la precedenza: Bamboo Files rilascia il telefono appena il disco è pronto, e una scheda che mostrava il telefono passa alla stessa cartella sul disco.

## Collegare il telefono

1. Collega il telefono e sbloccalo. Android condivide i suoi file solo mentre il telefono è sbloccato.
2. Nella notifica USB del telefono, scegli "Trasferimento file".
3. Il telefono compare sotto Questo Mac nella barra laterale, con un’icona a forma di telefono e il suo nome. Fai clic su di esso per aprirlo.

Mentre Bamboo Files lo usa, il telefono ha un pulsante di espulsione.

Se il telefono è impostato per aprirsi come disco, è elencato in grigio finché il disco non è pronto, il che può richiedere fino a un minuto. Fai clic su di esso per vedere perché è in attesa, oppure scegli Sfoglia in Bamboo Files per aprirlo subito. Bamboo Files tiene poi il telefono finché non lo espelli o lo scolleghi, e nel frattempo il disco non si apre.

Se il telefono non si apre, controlla che sia sbloccato e impostato su "Trasferimento file", e che nessun’altra app lo stia usando (Android File Transfer, OpenMTP, oppure Droidmount con il telefono già aperto come disco).

## Configurare il disco (facoltativo)

Per aprire i telefoni come disco, apri Impostazioni > Telefoni > Telefoni Android > Configura…

1. Fai clic su Installa macFUSE. Bamboo Files scarica il programma di installazione ufficiale, controlla che lo sviluppatore lo abbia firmato e che Apple lo abbia verificato, e lo apre. Il programma di installazione chiede la tua password una volta.
2. Fai clic su Apri Impostazioni di Sistema. Passa l’elenco a "Per categoria", fai clic su ⓘ accanto a "Estensioni del file system" e attiva macFUSE e macFUSE (local).

Quando entrambi i passaggi mostrano un segno di spunta, collega il telefono. Senza macFUSE, i telefoni si aprono comunque in Bamboo Files.

macFUSE può essere rimosso in qualsiasi momento con il suo programma di disinstallazione, in /Library/Filesystems/macfuse.fs/Contents/Resources.

## Impostazioni

In Impostazioni > Telefoni > Telefoni Android:

- **Apri i telefoni Android come disco** attiva o disattiva il disco. Se è disattivato, i telefoni si aprono in Bamboo Files.
- **Anche quando Bamboo Files è chiuso** mantiene in esecuzione in background un piccolo programma di supporto, Bamboo Phones, così un telefono si apre come disco nel Finder e nelle altre app anche con Bamboo Files chiuso. Si avvia quando esegui il login. macOS lo elenca in Impostazioni di Sistema > Generali > Elementi login ed estensioni, sotto Consenti in background. Con l’interruttore disattivato, i telefoni si aprono come disco solo mentre Bamboo Files è aperto. Funziona solo per la copia di Bamboo Files nella cartella Applicazioni, così una copia aperta dall’immagine disco o da Download non si avvia a ogni login.

## Copiare

Copia e sposta file da e verso il telefono come con qualsiasi cartella: trascinali, usa F5 e F6 tra due pannelli, oppure rilasciali sul telefono nella barra laterale. Un telefono conserva solo il contenuto di un file, quindi tag, commenti del Finder e permessi non vengono copiati sul telefono. Il telefono non ha un Cestino: i file eliminati sono persi per sempre, e Bamboo Files lo avvisa prima di eliminarli. Per Android Report.txt e report.txt sono lo stesso nome, quindi Bamboo Files non copia un file su un altro il cui nome differisce solo per le maiuscole. Si ferma e lo segnala.

La velocità dipende dal telefono e dal cavo. Un cavo USB 2 offre all’incirca da 5 a 20 MB/s.

Quando il telefono è aperto come disco e un file non può essere inviato (il telefono si è bloccato, la sua memoria è piena, il cavo si è staccato), non si perde nulla: viene conservata una copia e una notifica lo segnala. Fai clic con il tasto destro sul telefono nella barra laterale e scegli Mostra file non inviati.

## Anteprime

Quando Bamboo Files mostra il telefono stesso (non come disco), foto e video mostrano una piccola immagine al posto dell'icona del file, da una dimensione delle icone di 32 punti, nell'elenco e nella vista Icone.

- **Foto** (JPG, PNG, GIF, BMP, WebP, HEIC, HEIF, DNG): mostrano la piccola immagine che il telefono conserva per loro.
- **Video** (MP4, M4V, MOV, 3GP): mostrano un fotogramma. Bamboo Files legge solo le poche parti del video che gli servono, mai il file intero.

Solo le righe visibili ricevono un'anteprima, un attimo dopo che smetti di scorrere, e un'anteprima che non si carica viene riprovata una volta. Aspettano mentre copi verso il telefono o dal telefono, e tutto ciò che chiedi (aprire una cartella, copiare) passa per primo.

Alcuni file mantengono l'icona: altri tipi di video (MKV, WebM, AVI), file per cui il telefono non ha una piccola immagine, file danneggiati e video troppo grandi o troppo lenti da leggere in fretta. Un telefono bloccato o scollegato mostra solo icone.

Le piccole immagini sono conservate sul Mac, in ~/Library/Caches/cz.red-panda.bamboo/phone-thumbs, fino a 200 MB; le più vecchie vengono eliminate per prime. Mostrano il contenuto delle tue foto. Per eliminarle tutte, scegli Impostazioni > Telefoni > Elimina le anteprime del telefono.

## Modifiche fatte sul telefono

Il telefono non avvisa il Mac quando i suoi file cambiano. In Bamboo Files, ricarica la cartella (⌘R) per vedere una foto scattata con il telefono mentre è collegato.

Sul disco, Bamboo controlla ogni pochi secondi una cartella aperta del telefono, e così rileva le modifiche fatte da questo Mac. Il file system del telefono conserva l’elenco di una cartella dopo averlo letto, quindi una foto scattata con il telefono mentre è collegato potrebbe comparire solo dopo che il telefono è stato ricollegato.

## Espellere

Fai clic sul pulsante di espulsione accanto al telefono, oppure fai clic su di esso con il tasto destro e scegli Espelli. Bamboo non espelle il telefono mentre sta ancora copiando da o verso di esso.

Se il telefono era aperto in Bamboo Files, le sue schede passano alla tua cartella Inizio, e un clic sul telefono lo riapre. Un disco resta espulso finché non scolleghi il telefono e lo ricolleghi.

Quando nessuna scheda mostra il telefono per 30 secondi, Bamboo Files lo rilascia da solo, così un’altra app può usarlo.
