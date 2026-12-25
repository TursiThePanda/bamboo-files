# Archivi

## Estrarre

Fai clic con il tasto destro su un archivio > Estrai qui, oppure Estrai nell’altro pannello con due pannelli. Con "Il doppio clic su un archivio lo estrae" attivato in Impostazioni > Archivi, un doppio clic fa lo stesso.

Bamboo estrae ZIP, tar (gz, bz2, xz), 7z, RAR, xar e cpio, anche archivi cifrati e suddivisi. Un singolo file compresso (`log.txt.gz`, anche bz2 e xz) viene estratto come quel file. Per un archivio suddiviso, apri la prima parte (`name.7z.001`); Bamboo legge l’intera serie. Un archivio con un solo elemento all’interno viene estratto come quell’elemento; più elementi finiscono in una cartella con il nome dell’archivio.

Per un archivio cifrato Bamboo chiede la password, e la chiede di nuovo se era errata.

## Comprimere

Clic destro > Comprimi in ZIP crea un archivio nel formato scelto in Impostazioni > Archivi. Il nome del comando dice qual è. Comprimi con opzioni… apre una finestra di dialogo con il formato, una password (da digitare due volte) e la suddivisione in parti. Gli elementi con lo stesso nome provenienti da cartelle diverse vengono inclusi tutti; il secondo riceve un numero, per esempio report 2.pdf.

- ZIP conserva i dettagli di macOS come i tag e si apre ovunque.
- 7z e tar.xz creano i file più piccoli.
- Una password cifra ZIP e 7z con AES-256. Per 7z, Impostazioni > Archivi decide se anche i nomi dei file vengono nascosti.
- I link vengono salvati come link in ogni formato, non come i file a cui puntano.
- La suddivisione (7z e ZIP) divide l’archivio in parti di una dimensione data o in un numero di parti.

Bamboo non può creare archivi RAR. Per questo serve lo strumento a pagamento di RARLAB.

## Password

Con "Ricorda le password degli archivi nel portachiavi" attivato, una password che ha funzionato viene salvata e provata per prima la volta successiva. Dimentica le password salvate le rimuove tutte.

7z, RAR e gli archivi cifrati sono gestiti da 7-Zip, incluso nell’app.
