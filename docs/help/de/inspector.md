# Der Inspektor

⌥⌘P zeigt rechts im Fenster den Vorschaubereich. Oben steht eine Vorschau der ausgewählten Datei. Darunter ist der Inspektor: was Bamboo Files über die Datei weiß, in Abschnitten. Ein Klick auf den Titel eines Abschnitts klappt ihn zu; Bamboo Files merkt sich, welche Sie zugeklappt haben.

Jede Änderung, die Sie hier vornehmen (Zugriffsrechte, die Gruppe, „Geschützt“, „Versteckt“, „Endung ausblenden“), ist ein Schritt für „Bearbeiten > Widerrufen“ (⌘Z).

## Allgemein

Der Ordner, in dem die Datei liegt, ihre Größe mit der genauen Anzahl Bytes, die Daten, wann sie zuletzt geöffnet wurde, und ihre Tags. Zwei Schalter: **Endung ausblenden** blendet den Teil des Namens nach dem Punkt aus, und **Versteckt** blendet die Datei selbst aus (⇧⌘. blendet unsichtbare Dateien ein).

Bei einem Ordner zählt Bamboo Files, was darin ist: die Anzahl der Objekte und wie viel Platz sie belegen. Ein großer Ordner braucht eine Weile, und die Zahl wächst beim Zählen.

Bei einer Datei aus dem Internet oder aus Mail zeigt **Herkunft** die Adresse, von der sie geladen wurde, und die verweisende Seite, dazu welche App sie wann gesichert hat (Safari, Mail, Bamboo Files …), wie die Informationen im Finder. Die Angaben werden nur angezeigt, nie geändert; eine Datei ohne diese Markierungen hat die Zeile nicht.

Bei mehreren gewählten Objekten zeigt der Inspektor, wie viele es sind, ihre Gesamtgröße (Ordner werden mitgezählt) und den Ordner, in dem sie liegen.

## Öffnen mit

Die App, die die Datei öffnet. Wählen Sie eine andere, um die Datei damit zu öffnen oder um sie zur App für alle Dateien dieser Art zu machen.

## Zugriffsrechte

Lesen, Schreiben und Ausführen für „Eigentümer“, „Gruppe“ und „Jeder“, als Felder zum Ankreuzen. Dasselbe als Zahl: Geben Sie 644 ein und drücken Sie den Zeilenschalter. Die Gruppe wählen Sie aus den Gruppen, denen Sie angehören. **Geschützt** schützt die Datei vor Änderungen und vor dem Papierkorb. Den Eigentümer kann nur ein Administrator ändern, deshalb zeigt Bamboo Files ihn nur an.

Auf SFTP- und FTP-Servern lassen sich die Zugriffsrechte ebenfalls ändern, wenn der Server es erlaubt.

## Details nach Art der Datei

- Ein Bild: seine Größe in Pixeln, Kamera und Objektiv, Belichtung, Blende und ISO, das Aufnahmedatum und der Ort. Ein Klick auf den Ort öffnet ihn in Karten.
- Ein Video oder ein Lied: Dauer, Bildgröße, Codecs, Bitrate, Titel, Interpret und Album.
- Ein PDF: Seiten, Titel, Autor und ob es ein Passwort hat.
- Eine App: Version, das macOS, das sie braucht, und die Prozessoren, auf denen sie läuft.
- Eine Textdatei: Zeilen, Wörter, Kodierung und Zeilenenden.

Dateien auf einem Server zeigen nur „Allgemein“ und „Zugriffsrechte“.

## Prüfsumme

Eine Prüfsumme ist ein Fingerabdruck einer Datei. Websites geben oft eine neben einem Download an, damit Sie prüfen können, ob die Datei vollständig angekommen ist.

1. Wählen Sie den Algorithmus, den die Website nennt: SHA-256, SHA-512, SHA-1 oder MD5.
2. Klicken Sie auf „Berechnen“. Eine große Datei braucht eine Weile; „Stoppen“ bricht ab.
3. Setzen Sie die Prüfsumme von der Website in das Feld unter dem Ergebnis ein. Bamboo Files sagt, ob die beiden übereinstimmen.

„Kopieren“ legt das Ergebnis in die Zwischenablage. MD5 und SHA-1 sind alt: Eine Übereinstimmung zeigt, dass die Datei nicht beschädigt ist, aber nicht, dass niemand sie absichtlich verändert hat. Verwenden Sie SHA-256, wenn die Website es angibt.

## Time Machine

Wenn dieser Mac mit Time Machine gesichert wird, listet der Inspektor die älteren Versionen der ausgewählten Datei oder des ausgewählten Ordners auf. Das Sicherungsvolume muss verbunden sein, und Bamboo Files braucht Festplattenvollzugriff (siehe [Probleme und Antworten](troubleshooting.md)).

Klicken Sie auf „Versionen anzeigen“. Jede Version hat ihr Datum und ihre Größe, und die, die der Datei in ihrem jetzigen Zustand gleicht, ist mit „Wie jetzt“ markiert. Jede Version hat drei kleine Tasten; halten Sie den Zeiger über eine, um ihren Namen zu sehen:

- **Diese Version öffnen** zeigt die Version, ohne etwas zu ändern.
- **Als Kopie neben der Datei wiederherstellen** legt die alte Version unter einem neuen Namen neben die Datei.
- **Datei durch diese Version ersetzen** setzt nach einer Rückfrage die alte Version an die Stelle der Datei. Die Datei, die dort war, kommt in den Papierkorb.

Beides lässt sich mit ⌘Z widerrufen. Einen großen Ordner wiederherzustellen dauert eine Weile; „Stoppen“ bricht ab und entfernt, was bis dahin geschrieben wurde.

Rechtsklick auf eine Datei oder einen Ordner auf diesem Mac > Ältere Versionen anzeigen öffnet den Vorschaubereich dafür mit aufgeklapptem Abschnitt und listet die Versionen sofort auf.
