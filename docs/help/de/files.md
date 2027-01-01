# Mit Dateien arbeiten

## Kopieren, bewegen und einsetzen

Kopieren Sie mit ⌘C und setzen Sie mit ⌘V ein. Um zu bewegen statt zu kopieren, verwenden Sie dort, wo Sie einsetzen würden, ⌥⌘V („Hierher bewegen“), oder schneiden Sie vorher mit ⌘X aus. Drag & Drop funktioniert innerhalb von Bamboo Files und von und zu anderen Apps. Mit zwei Bereichen kopiert F5 die Auswahl in den anderen Bereich und F6 bewegt sie.

Kopier- und Bewegungsvorgänge kommen in eine Warteschlange unten im Fenster. Sie zeigt Fortschritt und Geschwindigkeit und hat Tasten zum Anhalten und Stoppen. Es läuft immer nur ein Auftrag, damit sich zwei Kopiervorgänge nicht um ein Volume streiten; nur das Öffnen und Sichern einer Datei auf einem Server wartet nicht darauf. Eine Kopie bekommt ihren Namen, wenn sie vollständig ist; bis dahin ist sie eine unsichtbare Datei. Kopieren auf demselben APFS-Volume erzeugt einen Klon, der sofort fertig ist und keinen zusätzlichen Platz belegt.

Wenn dort schon ein Objekt mit demselben Namen liegt, fragt Bamboo: **Ersetzen**, **Überspringen** oder **Beide behalten**. Haben zwei Ordner denselben Namen, gibt es auch **Zusammenführen**: Das behält, was nur im vorhandenen Ordner liegt, während Ersetzen den ganzen vorhandenen Ordner in den Papierkorb legt. Überspringen gibt es, wenn mehrere Objekte kopiert werden, auch innerhalb des einen Ordners, den Sie zusammenführen. Der Dialog zeigt beide Objekte nebeneinander: Vorschau, Größe und Datum jedes Objekts, das neuere und das größere sind markiert (bei einem Server das, was seine Liste liefert). **Auf alle anwenden** macht dasselbe für den Rest des Auftrags; Ordner, die sich nicht zusammenführen lassen, werden immer neu gefragt. Auch nach einem Ersetzen, das dort gewählt wurde, wo es einen Papierkorb gibt, wird neu gefragt, sobald der Auftrag einen Ort ohne Papierkorb erreicht; dasselbe gilt für *Nur ältere ersetzen* unten. Das Menü **Für alle** legt stattdessen eine Regel für jeden Konflikt fest: *Jedes Mal fragen*, *Nur ältere ersetzen* oder *Gleiche überspringen* (gleiche Größe und gleiches Datum). Die geltende Regel wird beim nächsten Mal angezeigt, und *Jedes Mal fragen* hebt sie auf. Auf einem Server oder Share ohne Papierkorb löscht Ersetzen das vorhandene Objekt endgültig und lässt sich nicht widerrufen; der Dialog sagt das, und der Zeilenschalter bedeutet dann „Beide behalten“. Esc bricht immer ab.

Wenn sich eine Datei in einem Ordner nicht kopieren lässt, bricht das Kopieren dieses Ordners ab und Bamboo entfernt, was es geschrieben hat, damit kein halb kopierter Ordner zurückbleibt. Beim Bewegen wird das Original nie gelöscht, bevor die ganze Kopie angekommen ist.

Eine Ausnahme ist ein Ordner von einem Server: Ein Objekt, das der Server verweigert (ein Link ins Leere, eine Datei, die Sie nicht lesen dürfen), wird ausgelassen und am Ende genannt, der Rest wird kopiert. Beim Bewegen bleibt dieses Objekt auf dem Server.

Halten Sie ein gezogenes Objekt etwa eine Sekunde über einen Ordner, öffnet sich der Ordner, sodass Sie das Objekt tiefer darin ablegen können, wie im Finder.

## Auswählen

Klicken Sie auf ein Objekt, um es auszuwählen. Ein ⇧-Klick wählt alles bis dorthin aus, ein ⌘-Klick fügt ein Objekt hinzu oder entfernt es, ⌘A wählt alles aus. Sie können auch ein Rechteck aufziehen: In der Symbolansicht beginnen Sie auf einer leeren Fläche, in der Detailansicht irgendwo in einer Zeile, nur nicht auf dem Symbol oder dem Namen. Ein Ziehen, das auf dem Symbol oder dem Namen beginnt, bewegt die Dateien.

## Neu, umbenennen, duplizieren

- Neuer Ordner: ⇧⌘N. Neue Textdatei: „Ablage > Neue Textdatei“.
- Umbenennen: F2 oder Rechtsklick > „Umbenennen“. Würde der neue Name die Dateiendung entfernen oder ändern (stary.zip zu zprava), fragt Bamboo wie der Finder nach: Endung beibehalten (Return), neuen Namen verwenden oder Abbrechen (Esc). Bei Ordnern und bei einer reinen Änderung der Groß-/Kleinschreibung der Endung fragt es nicht.
- Duplizieren: ⌘D.
- Neuer Ordner mit Auswahl: ⌃⌘N legt neben den ausgewählten Objekten einen Ordner an und bewegt sie hinein.
- Pfad kopieren: ⌥⌘C kopiert den vollständigen Pfad der ausgewählten Objekte oder des Ordners, in dem Sie sich befinden.

## Viele Dateien auf einmal umbenennen

Wählen Sie mehrere Objekte aus und drücken Sie F2 („Ablage > 3 Objekte umbenennen…“). ⇧F2 öffnet dasselbe Dialogfenster auch für ein einzelnes Objekt. Es zeigt oben die Schritte und darunter eine Tabelle mit jedem alten und neuen Namen. Der Teil eines Namens, der sich ändert, ist farbig.

Fügen Sie so viele Schritte hinzu, wie Sie brauchen. Sie laufen von oben nach unten ab, und Sie können sie nach oben und unten bewegen:

- **Suchen und ersetzen**: mit oder ohne Beachtung der Groß-/Kleinschreibung. Ist „Regulärer Ausdruck“ eingeschaltet, steht `$1` im Ersatz für die erste Gruppe in Klammern.
- **Nummer**: wo sie beginnt, um wie viel sie jedes Mal wächst, wie viele Stellen sie hat und ob sie vor dem Namen, nach ihm oder an seiner Stelle steht. Die Nummern folgen der Reihenfolge, in der der Ordner sortiert ist.
- **Datum**: der Tag, an dem ein Foto aufgenommen wurde, oder das Änderungs- oder Erstellungsdatum der Datei, in einem von vier Formaten.
- **Groß-/Kleinschreibung**.
- **Text hinzufügen** am Anfang oder am Ende.

Unter den Schritten speichert **Regeln** Schritte unter einem Namen: *Schritte sichern als …* sichert die aktuellen Schritte, eine gesicherte Regel in der Liste holt ihre Schritte zurück, und *Regel umbenennen* und *Regel löschen* ändern die Liste. Wird ein bereits vergebener Name verwendet, fragt Bamboo vor dem Ersetzen der Schritte, und Regel löschen fragt zuerst nach. Die Regeln bleiben nur auf diesem Mac.

Die Endung bleibt unverändert, solange Sie „Auch Erweiterungen ändern“ nicht einschalten. Ein Name, der nicht verwendet werden kann, ist rot, mit dem Grund daneben: ein leerer Name, ein Name, den zwei Objekte bekämen, einer, der schon im Ordner vorhanden ist. „Umbenennen“ bleibt deaktiviert, bis jeder Name in Ordnung ist.

Das ganze Umbenennen ist ein Schritt für „Bearbeiten > Widerrufen“. Es funktioniert in Ordnern auf diesem Mac und auf aktivierten Volumes, nicht auf SFTP-, FTP- und S3-Servern oder Telefonen und nicht in „Zuletzt benutzt“, Tags oder Suchergebnissen.

## Bilder drehen

Rechtsklick auf ein oder mehrere Bilder > Nach links drehen oder Nach rechts drehen dreht sie, ohne den Betrachter zu öffnen. Wie im Betrachter ändert sich nur die in der Datei gespeicherte Richtung, das Bild wird nicht neu komprimiert. Die Befehle gibt es für JPEG-, HEIC-, PNG-, TIFF- und Photoshop-Dateien. Ein ⌘Z macht alle gemeinsam gedrehten Bilder rückgängig. Lässt sich ein Bild nicht drehen, nennt eine Meldung es.

## Bilder umwandeln

Rechtsklick auf ein oder mehrere Bilder > Bild umwandeln … öffnet ein Fenster mit dem Format (JPEG, HEIC oder PNG), der Qualität, der Größe (Original, 640, 1280, 2560 Pixel oder eine eigene längste Seite) und Metadaten entfernen (EXIF, GPS), was standardmäßig aus ist. Jedes Ergebnis ist eine neue Datei neben dem Original, benannt wie „photo 2.jpg“; das Original wird nie geändert. Animierte und mehrseitige Bilder (GIF, APNG, TIFF-Seiten) und RAW-Fotos werden übersprungen, und die Warteschlange meldet das. Die Bilder werden vom isolierten Decoder gelesen und geschrieben, nicht von der App selbst.

## Der Papierkorb

⌘⌫ legt die Auswahl in den Papierkorb, aus dem sie zurückgelegt werden kann. Auf einer Netzwerkfreigabe ohne Papierkorb fragt Bamboo vorher, weil die Dateien endgültig gelöscht würden. Wo sich ein Löschen nicht widerrufen lässt, ist in der Rückfrage „Abbrechen“ die Standardwahl: Der Zeilenschalter und Esc brechen beide ab.

Der Papierkorb in der Seitenleiste öffnet ihn. macOS erlaubt nur Apps mit Festplattenvollzugriff, in den Papierkorb zu sehen, deshalb zeigt Bamboo eine Taste, die die richtige Seite der Systemeinstellungen öffnet. Aktivieren Sie dort Bamboo Files und öffnen Sie den Papierkorb erneut. „Papierkorb entleeren“ fragt nach, bevor etwas gelöscht wird. Dabei wird auch der Papierkorb der anderen verbundenen Volumes entleert, und die Frage sagt das. Ein Volume, das länger als zwei Sekunden für die Antwort braucht, etwa weil die Festplatte erst anlaufen muss, wird ausgelassen; entleeren Sie den Papierkorb erneut, sobald es bereit ist.

Dateien auf SFTP-, FTP- und S3-Servern haben keinen Papierkorb: Sie werden endgültig gelöscht, und Bamboo sagt das vor dem Löschen.

## Tags

Bamboo verwendet die Tags des Finder, die bei den Dateien gespeichert sind. Dateien mit Tags zeigen farbige Punkte neben dem Namen. Rechtsklick > „Tags“ fügt ein Tag hinzu oder entfernt es. Tags in der Seitenleiste listen alle Dateien mit diesem Tag auf. „Einstellungen > Tags“ benennt Tags um und ändert ihre Farben.

## Informationen

⌘I (und Informationen im Menü „Ablage“ und im Kontextmenü) zeigt den [Inspektor](inspector.md) neben den Dateien, für die gewählte Datei oder den gewählten Ordner. Erneut gedrückt, blendet es den Inspektor aus. Er zeigt Größe, Daten, Ort, Herkunft und die Zugriffsrechte: Lesen, Schreiben und Ausführen, dasselbe als Zahl, Eigentümer, Gruppe und Schutz. Ist nichts gewählt, zeigt er den aktuellen Ordner. Auf SFTP- und FTP-Servern ändert der Inspektor auch die Zugriffsrechte, wenn der Server es erlaubt. Solange er sichtbar ist, heißt der Eintrag „Infos ausblenden“.

## Widerrufen

„Bearbeiten > Widerrufen“ (⌘Z) nimmt wie im Finder das letzte „In den Papierkorb legen“, Umbenennen, Bewegen, Kopieren, Duplizieren, den letzten neuen Ordner oder die letzte neue Textdatei zurück. Dasselbe gilt für das Umbenennen vieler Dateien, geänderte Zugriffsrechte und ein im Bildbetrachter gedrehtes Bild. „Bearbeiten > Wiederholen“ (⇧⌘Z) führt es erneut aus. Wird ein Kopiervorgang widerrufen, kommen die Kopien in den Papierkorb. Vorgänge auf SFTP-, FTP- und S3-Servern lassen sich nicht widerrufen, weil ein Server keinen Papierkorb hat.

## Dateien öffnen

Der Zeilenschalter oder ein Doppelklick öffnet eine Datei in ihrer Standard-App. Rechtsklick > „Öffnen mit“ wählt eine andere App. Bilder öffnen sich im Betrachter von Bamboo Files; siehe [Bilder](pictures.md). Eine Datei auf einem Server wird zuerst geladen; unter [Server und Netzwerkordner](servers.md) steht, wie Änderungen zurück auf den Server kommen.

## Speicherplatzkarte

Klicken Sie mit der rechten Maustaste auf einen Ordner, ein Volume oder einen Favoriten und wählen Sie **Speicherplatzkarte zeigen** (oder denselben Befehl im Menü „Ablage“), um zu sehen, was den Platz belegt. Jedes Objekt des Ordners ist eine Karte: Je größer die Karte, desto mehr Platz belegt es auf dem Volume, das größte oben links. Die Karte eines Ordners hat eine Kopfzeile mit Name und Größe und zeigt, was darin liegt; öffnen Sie sie, um tiefer zu gehen. Die ersten sieben Objekte haben je eine Farbe, dieselbe wie in der Liste neben der Karte, der Rest ist grau. Die Karte füllt sich, während Bamboo zählt; die Schaltfläche „Stopp“ in der Fensterkopfzeile beendet das Zählen vorzeitig und behält, was gefunden wurde, **Erneut scannen** beginnt von vorn.

Bewegen Sie die Maus über ein Teil, um in einer Blase Name, Ort, Größe und Anteil zu sehen; die zugehörige Zeile der Liste leuchtet ebenfalls auf, und umgekehrt. Ein Klick öffnet einen Ordner oder zeigt bei einer Datei Pfad und Größe unter der Karte, auf der Karte und in der Liste gleich. Zurück geht es mit der Schaltfläche „Nach oben“, mit Esc oder einem Schritt des Pfads über der Karte. Eine Karte **Kleinere Objekte** steht für viele Objekte, die zu klein zum Zeichnen sind. Mit Rechtsklick auf alles, auch auf die Kopfzeile einer Karte, erhalten Sie **Im übergeordneten Ordner zeigen**, **Im Finder zeigen** und **In den Papierkorb legen**. Das Ablegen im Papierkorb lässt sich mit Bearbeiten > Widerrufen rückgängig machen, und die Karte rechnet die Größen ohne neuen Scan neu.

Neben der Karte steht eine Liste der größten Objekte des gezeigten Ordners mit Größe und Anteil. Sie zeigt dieselben Objekte wie die Karte und ist für VoiceOver gedacht: Jede Zeile nennt Name, Art, Größe und Anteil, und die Aktion „Öffnen“ geht in einen Ordner.

Die Summe kann von der Anzeige im Finder abweichen. Bamboo addiert, was Dateien auf dem Volume belegen. Auf einem APFS-Volume können Klone (Kopien mit gemeinsamen Daten) und Schnappschüsse doppelt gezählt werden, und eine Datei mit mehreren Namen wird einmal gezählt. Verstehen Sie die Zahlen als guten Hinweis, wohin der Platz ging, nicht als genaue Bilanz.

Manche Ordner lassen sich ohne **Festplattenvollzugriff** nicht lesen. Ohne ihn nennt die Karte, wie viele gesperrt blieben, und bietet eine Taste, die die Systemeinstellungen öffnet; schalten Sie dort Bamboo Files ein und scannen Sie erneut. Bamboo Files kann ihn nicht selbst einschalten. Ist er schon an, bleiben trotzdem einige Systemordner gesperrt, weil macOS sie vor jeder App schützt. Die Karte sagt das und fragt nicht erneut nach dem Zugriff; das ist normal, und der Hinweis lässt sich schließen.
