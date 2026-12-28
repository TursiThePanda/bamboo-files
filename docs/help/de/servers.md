# Server und Netzwerkordner

## Verbinden

„Ablage > Mit Server verbinden …“ (⌘K) oder „Mit Server verbinden …“ im Abschnitt „Server“ der Seitenleiste öffnet den Verbindungsdialog. Wählen Sie das Protokoll, geben Sie den Server und die übrigen Angaben ein und klicken Sie auf „Verbinden“. Ist „Unter ‚Server‘ in der Seitenleiste sichern“ markiert, bleibt der Server in der Seitenleiste, und ein Klick verbindet ihn erneut. Ein neuer Server wird gesichert, sobald die Verbindung steht. In das Feld „Server“ können Sie eine ganze Adresse wie smb://nas/photos einsetzen; Bamboo Files verteilt sie auf die richtigen Felder. Name, Symbol und Gruppe stehen unter „Weitere Optionen“. Klicken Sie einen gesicherten Server mit der rechten Maustaste an, um ihn zu bearbeiten, in der Seitenleiste umzubenennen oder zu entfernen.

Passwörter werden in Ihrem Schlüsselbund „Anmeldung“ aufbewahrt, nie in einer Datei.

Wenn Sie bei einem gespeicherten Server den Host oder das Protokoll ändern, sendet Bamboo das alte Passwort nicht an die neue Adresse: Es vergisst es und fragt beim nächsten Verbinden nach einem neuen (oder Sie geben eines im Bearbeiten-Dialog ein).

Sie können auch eine Adresse in die Pfadleiste (⌘L) eingeben: `smb://nas.local/share`, `nfs://server/export`, `https://dav.example.com/files`, `sftp://user@host/folder`, `ftp://host/folder`, `s3://ACCESSKEY@endpoint/bucket`. Bei einem Server, der noch nicht gesichert ist, öffnet sich der Verbindungsdialog bereits ausgefüllt.

Server in Ihrem lokalen Netzwerk, die sich selbst ankündigen (SMB, NFS, WebDAV, SFTP), erscheinen von allein im Abschnitt „In diesem Netzwerk“ unter „Server“. Ein Klick darauf verbindet; macOS fragt nach Anmeldung und Freigabe, wo es nötig ist. Freigaben, die der Finder oder eine andere App verbunden hat, stehen unter „Server“, bis sie getrennt werden. Mit einem Rechtsklick und „Zu Servern hinzufügen…“ bleiben sie dort.

## Symbol, Farbe und Gruppen

Im Verbindungsdialog wählen Sie unter „Symbol“ ein Symbol und eine Farbe für den Server; „Standard nach Protokoll“ behält das Symbol des Protokolls. Sobald es eine Gruppe gibt, legt „Gruppe“ den Server darin ab. Dieselben Optionen gibt es unter „Einstellungen > Server“, wo Sie auch Gruppen anlegen, umbenennen, zuklappen und löschen, sowie in der Seitenleiste: Server mit der rechten Maustaste anklicken > „In Gruppe bewegen“; Gruppe mit der rechten Maustaste anklicken > „Umbenennen“ oder „Gruppe löschen…“.

## SMB, NFS und WebDAV

Diese werden so aktiviert wie mit „Mit Server verbinden“ im Finder: Die Freigabe erscheint unter /Volumes, und jede App kann sie nutzen.

„Beim Start von Bamboo verbinden und nach Ruhezustand oder Netzwerkwechsel neu verbinden“ hält die Freigabe aktiviert, solange Bamboo Files geöffnet ist. Wenn der Mac aufwacht oder das Netzwerk wechselt, wartet Bamboo auf das Netzwerk und aktiviert die Freigabe erneut. Die Seitenleiste zeigt, ob ein Server verbunden ist, gerade verbunden wird oder nicht erreichbar ist. Wenn der Server Name oder Passwort ablehnt, versucht Bamboo es nicht von selbst erneut, weil viele Server ein Konto nach mehreren falschen Anmeldungen sperren. Verbinden Sie von Hand oder bearbeiten Sie den Server, dann geht es weiter.

WebDAV läuft über HTTPS. Für ein NAS zu Hause oder einen Testserver im lokalen Netzwerk ohne HTTPS schalten Sie im Verbindungsdialog „Reines HTTP ohne TLS (nur Testserver im LAN)“ ein oder geben in der Pfadleiste eine Adresse mit `http://` oder `webdav://` ein (`https://` und `davs://` lassen es aus). Über reines HTTP werden Dateien unverschlüsselt übertragen, bei der Anmeldung mit Basic auch das Passwort: Nutzen Sie es nur in einem Netzwerk, dem Sie vertrauen. Der Schalter ist standardmäßig aus und wird beim Wechsel des Protokolls nicht übernommen. Verlangt der Server keine Anmeldung, lassen Sie den Benutzernamen leer: Bamboo verbindet sich dann als Gast. Ein Server, der eine Anmeldung verlangt, meldet das, und Sie geben Benutzernamen und Passwort ein.

## SFTP

Bamboo nutzt das ssh des Mac und funktioniert deshalb wie `ssh` im Terminal: Ihre Schlüssel in ~/.ssh, der ssh-Agent, Aliasse aus ~/.ssh/config (Host, User, Port, ProxyJump) und known_hosts. Der Server kann ein Alias aus ~/.ssh/config sein. Ein leerer Ordner öffnet Ihren Benutzerordner auf dem Server.

Braucht ssh ein Passwort oder die Passphrase eines Schlüssels, zeigt Bamboo einen eigenen Dialog. Eine Frage, die vom Server selbst kommt (zum Beispiel ein Einmalcode), trägt den Namen des Servers als Titel, damit Sie wissen, dass die Antwort dorthin geht. Wenn Sie sich zum ersten Mal mit einem Server verbinden, zeigt Bamboo den Fingerabdruck seines Schlüssels und fragt wie ssh, ob Sie ihm vertrauen.

## FTP und FTPS

Wählen Sie die Verschlüsselung im Verbindungsdialog: keine, explizites TLS (Port 21) oder implizites TLS (Port 990). Ohne TLS sendet FTP Passwort und Dateien unverschlüsselt. Lassen Sie den Benutzernamen für anonymes FTP leer.

„Selbstsigniertes Zertifikat akzeptieren“ ist für Ihr eigenes Gerät im lokalen Netzwerk gedacht, etwa ein NAS oder einen Router mit eigenem Zertifikat. Ohne diese Option wird ein Zertifikat abgelehnt, dem der Mac nicht vertraut.

Bei der ersten Verbindung zeigt Bamboo Files den SHA-256-Fingerabdruck des Zertifikats. Vergleichen Sie ihn mit dem, den Ihr Gerät anzeigt, und klicken Sie dann auf Verbinden. Bamboo Files merkt sich dieses Zertifikat und verweigert die Verbindung, falls der Server einmal ein anderes vorlegt. Hat das Gerät wirklich ein neues Zertifikat bekommen, bearbeiten Sie den Server und schalten Sie die Option aus und wieder ein.

## S3

Amazon S3 und kompatible Server: MinIO, RustFS, Garage, Ceph, Backblaze B2, Wasabi und andere. Geben Sie als Server den Endpunkt ein (`s3.amazonaws.com` für Amazon), dazu den Zugriffsschlüssel und den geheimen Schlüssel sowie die Region, falls Ihr Anbieter eine verlangt. Lassen Sie den Bucket leer, um alle Buckets zu sehen.

Auf der obersten Ebene erzeugt „Neuer Ordner“ einen Bucket. Bamboo fragt zuerst nach dem Namen, denn S3 kann einen Bucket nicht umbenennen. Große Dateien werden in Teilen hochgeladen. Die Speicherklasse für neue Dateien legen Sie für jeden Server im Verbindungsdialog unter „Weitere Optionen“ fest.

## Mit Serverdateien arbeiten

SFTP, FTP und S3 zeigt Bamboo selbst an, deshalb sehen andere Apps sie nicht als Volumes. In Bamboo funktionieren sie wie jeder Ordner: Dateien kopieren, einsetzen und hinein- und herausziehen, umbenennen, Ordner anlegen, löschen. Übertragungen laufen über dieselbe Warteschlange wie lokale Kopien, mit Fortschritt, Anhalten und Stoppen.

Löschen auf einem Server ist endgültig; Bamboo fragt vorher.

Beim Öffnen wird eine Datei zuerst in eine lokale Kopie geladen. Wenn Sie sie in der App sichern, in der Sie sie bearbeitet haben, sendet Bamboo sie zurück an den Server. Hat jemand die Datei in der Zwischenzeit auf dem Server geändert, fragt Bamboo, ob Ihre Version hochgeladen werden soll. „Einstellungen > Server“ schaltet das aus. Erreichen die Änderungen den Server nicht, bevor Sie Bamboo beenden, bleibt Ihre Version auf diesem Mac, und Bamboo bietet beim nächsten Start an, sie hochzuladen. Bamboo behält bis zu etwa 1 GB dieser Kopien und entfernt die am längsten nicht benutzten, nie aber eine mit Änderungen, die nicht auf dem Server sind.

Von einem Server geladene Dateien erhalten dieselbe Quarantäne-Markierung wie Downloads in Safari, sodass macOS eine App oder ein Skript prüft, bevor es ausgeführt wird.
