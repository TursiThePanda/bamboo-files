# Probleme und Antworten

## macOS meldet, dass Bamboo Files nicht geöffnet werden kann

Bamboo Files ist nicht mit einem kostenpflichtigen Apple-Entwicklerzertifikat signiert, deshalb blockiert macOS es beim ersten Mal. Öffnen Sie „Systemeinstellungen > Datenschutz & Sicherheit“, scrollen Sie nach unten zur Meldung über Bamboo Files und klicken Sie auf „Dennoch öffnen“. Das ist nur einmal nötig; Updates öffnen sich ohne diesen Schritt.

## macOS fragt immer wieder, ob Bamboo Files einen Ordner öffnen darf

macOS schützt Schreibtisch, Dokumente, Downloads, iCloud Drive und andere Cloud-Laufwerke, Netzwerkvolumes und externe Volumes. Ohne Festplattenvollzugriff fragt es beim ersten Mal, wenn Bamboo Files einen dieser Orte öffnet. Um einmal für alle zu antworten, öffnen Sie „Einstellungen > Allgemein > Zugriff auf Dateien“ und klicken Sie auf „Aktivieren …“, oder gehen Sie zu „Systemeinstellungen > Datenschutz & Sicherheit > Festplattenvollzugriff“ und aktivieren Sie Bamboo Files. macOS bittet Sie eventuell, Bamboo Files erneut zu öffnen.

Voller Festplattenzugriff bedeutet Vertrauen in alles, was unter Ihrem Benutzerkonto läuft. Bamboo Files ist nicht mit einem kostenpflichtigen Apple-Zertifikat signiert, daher kann macOS es nicht von einem anderen Programm unterscheiden, das sich als Bamboo Files ausgibt. Schalten Sie den vollen Festplattenzugriff nur ein, wenn Sie auch den anderen Programmen vertrauen, die Sie installieren.

Die Berechtigung bleibt erhalten, wenn sich Bamboo Files aktualisiert. Bamboo Files bietet dies einmal an, beim ersten Start.

## Der Papierkorb sieht leer aus oder meldet, dass er Zugriff braucht

macOS zeigt den Papierkorb nur Apps mit Festplattenvollzugriff. Aktivieren Sie ihn wie oben beschrieben und öffnen Sie den Papierkorb erneut.

## Eine Netzwerkfreigabe verbindet sich nicht neu

Prüfen Sie, ob „Beim Start von Bamboo verbinden und nach Ruhezustand oder Netzwerkwechsel neu verbinden“ für den Server eingeschaltet ist (Rechtsklick darauf in der Seitenleiste > „Bearbeiten …“). Bamboo verbindet nur neu, solange es geöffnet ist. Wenn der Server in Ihrem Heimnetz steht und Sie unterwegs sind, muss zuerst ein VPN verbunden sein.

## SFTP fragt jedes Mal nach einem Passwort

Bamboo nutzt das ssh des Mac. Richten Sie einen Schlüssel ein (`ssh-keygen`, dann `ssh-copy-id user@host`), dann meldet sich ssh ohne Passwort an, in Bamboo genauso wie im Terminal. Ein im Verbindungsdialog gesichertes Passwort wird im Schlüsselbund aufbewahrt.

## FTPS lehnt das Zertifikat ab

Einem NAS oder Router mit eigenem Zertifikat vertraut der Mac nicht. Bearbeiten Sie den Server und markieren Sie „Selbstsigniertes Zertifikat akzeptieren“. Tun Sie das nur bei Ihren eigenen Geräten.

## „Im Finder zeigen“ in einer anderen App öffnet weiterhin den Finder

Beenden Sie die andere App, nachdem Sie „‚Im Finder zeigen‘ in Bamboo Files öffnen“ eingeschaltet haben, und öffnen Sie sie erneut. Apps lesen die Einstellung beim Start.

## Etwas anderes

Melden Sie es unter <https://github.com/TursiThePanda/bamboo-files/issues> und geben Sie an, was Sie getan haben, was passiert ist und welche Version unter „Bamboo Files > Über Bamboo Files“ steht.
