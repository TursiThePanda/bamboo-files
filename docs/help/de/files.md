# Mit Dateien arbeiten

## Kopieren, bewegen und einsetzen

Kopieren Sie mit ⌘C und setzen Sie mit ⌘V ein. Um zu bewegen statt zu kopieren, verwenden Sie dort, wo Sie einsetzen würden, ⌥⌘V („Hierher bewegen“), oder schneiden Sie vorher mit ⌘X aus. Drag & Drop funktioniert innerhalb von Bamboo Files und von und zu anderen Apps. Mit zwei Bereichen kopiert F5 die Auswahl in den anderen Bereich und F6 bewegt sie.

Kopier- und Bewegungsvorgänge kommen in eine Warteschlange unten im Fenster. Sie zeigt Fortschritt und Geschwindigkeit und hat Tasten zum Anhalten und Stoppen. Es läuft immer nur ein Auftrag, damit sich zwei Kopiervorgänge nicht um ein Volume streiten. Kopieren auf demselben APFS-Volume erzeugt einen Klon, der sofort fertig ist und keinen zusätzlichen Platz belegt.

Wenn dort schon eine Datei mit demselben Namen liegt, fragt Bamboo: „Ersetzen“, „Überspringen“ oder „Beide behalten“, mit einem Feld, um für den Rest dasselbe zu tun.

## Neu, umbenennen, duplizieren

- Neuer Ordner: ⇧⌘N. Neue Textdatei: „Ablage > Neue Textdatei“.
- Umbenennen: F2 oder Rechtsklick > „Umbenennen“.
- Duplizieren: ⇧⌘D.
- Pfad kopieren: ⌥⌘C kopiert den vollständigen Pfad der ausgewählten Objekte oder des Ordners, in dem Sie sich befinden.

## Der Papierkorb

⌘⌫ legt die Auswahl in den Papierkorb, aus dem sie zurückgelegt werden kann. Auf einer Netzwerkfreigabe ohne Papierkorb fragt Bamboo vorher, weil die Dateien endgültig gelöscht würden.

Der Papierkorb in der Seitenleiste öffnet ihn. macOS erlaubt nur Apps mit Festplattenvollzugriff, in den Papierkorb zu sehen, deshalb zeigt Bamboo eine Taste, die die richtige Seite der Systemeinstellungen öffnet. Aktivieren Sie dort Bamboo Files und öffnen Sie den Papierkorb erneut. „Papierkorb entleeren“ fragt nach, bevor etwas gelöscht wird.

Dateien auf SFTP-, FTP- und S3-Servern haben keinen Papierkorb: Sie werden endgültig gelöscht, und Bamboo sagt das vor dem Löschen.

## Tags

Bamboo verwendet die Tags des Finder, die bei den Dateien gespeichert sind. Dateien mit Tags zeigen farbige Punkte neben dem Namen. Rechtsklick > „Tags“ fügt ein Tag hinzu oder entfernt es. Tags in der Seitenleiste listen alle Dateien mit diesem Tag auf. „Einstellungen > Tags“ benennt Tags um und ändert ihre Farben.

## Informationen

⌘I öffnet die Informationen zur Auswahl: Größe, Daten, Ort und die Zugriffsrechte: Lesen, Schreiben und Ausführen, dasselbe als Zahl, Eigentümer, Gruppe und Schutz. Auf SFTP- und FTP-Servern ändert das Informationsfenster auch die Zugriffsrechte, wenn der Server es erlaubt.

## Widerrufen

„Bearbeiten > Widerrufen“ (⌘Z) nimmt wie im Finder das letzte „In den Papierkorb legen“, Umbenennen, Bewegen, Kopieren, Duplizieren, den letzten neuen Ordner oder die letzte neue Textdatei zurück. „Bearbeiten > Wiederholen“ (⇧⌘Z) führt es erneut aus. Wird ein Kopiervorgang widerrufen, kommen die Kopien in den Papierkorb. Vorgänge auf SFTP-, FTP- und S3-Servern lassen sich nicht widerrufen, weil ein Server keinen Papierkorb hat.

## Dateien öffnen

Der Zeilenschalter oder ein Doppelklick öffnet eine Datei in ihrer Standard-App. Rechtsklick > „Öffnen mit“ wählt eine andere App. Eine Datei auf einem Server wird zuerst geladen; unter [Server und Netzwerkordner](servers.md) steht, wie Änderungen zurück auf den Server kommen.
