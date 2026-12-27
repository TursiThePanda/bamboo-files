# Suchen

⌘F oder die Lupe am Ende des Pfads macht aus der Pfadleiste ein Suchfeld. Geben Sie einen Teil eines Namens ein. Bamboo durchsucht den Ordner, in dem Sie sich befinden, und alle Ordner darunter, ohne auf Groß- und Kleinschreibung oder Akzente zu achten, und aktualisiert die Ergebnisse während der Eingabe.

Auf den Volumes Ihres Mac nutzt die Suche den Spotlight-Index und ist sofort fertig. Ordner, die Spotlight nicht indiziert hat (Netzwerkfreigaben, verborgene Ordner, vom Index ausgenommene Volumes), durchläuft Bamboo selbst, was länger dauert.

Esc oder das ✕ im Feld führt zurück zum Ordner. Auch „Zurück“ führt zurück zu dem Ordner, in dem Sie gesucht haben.

## Auf Servern (SFTP, FTP, S3)

Auf einem SFTP-, FTP- oder S3-Server ist nichts indiziert, deshalb fragt Bamboo den Server. Tippen im Suchfeld filtert nur den Ordner, in dem Sie sind, während Sie schreiben. Mit der Eingabetaste oder „Auch in Unterordnern suchen“ werden auch die Ordner darunter durchsucht; die Treffer erscheinen, sobald sie eintreffen, mit dem Ordner, in dem sie liegen, und eine Leiste unter der Liste zeigt den Fortschritt und „Abbrechen“ (Esc macht dasselbe).

Damit eine Suche nicht endlos läuft und den Server nicht überlastet, endet sie an diesen Grenzen: Ordner bis 12 Ebenen tief, 5.000 Ordner, 2.000 Treffer und 3 Minuten. Bei S3 gibt es keine Ordner zu durchlaufen: Bamboo liest die Dateiliste seitenweise (je 1.000 Dateien) und hört nach 200 Seiten auf. Endet eine Suche an einer Grenze oder konnte ein Ordner nicht gelesen werden, steht unter der Liste „Unvollständig“ mit dem Grund, und „Fortsetzen“ macht dort weiter, wo die Suche aufgehört hat. Ordner, die nicht gelesen werden konnten, werden übersprungen und gezählt.

Ein FTP-Server wird über eine zweite Verbindung durchsucht, damit der Ordner, in dem Sie stöbern, benutzbar bleibt. Erlaubt der Server keine zweite Verbindung, fragt Bamboo, ob die Suche die Verbindung des Fensterbereichs mitbenutzen darf; der Bereich und seine Übertragungen warten dann, bis die Suche endet.

Bei S3 ist je 1.000 aufgelisteter Dateien eine Anfrage, und bei kostenpflichtigem Speicher kosten Anfragen ein wenig. Die Suche in einem ganzen Bucket wird deshalb zuerst erfragt; günstiger ist es, erst einen Ordner im Bucket zu öffnen und dort zu suchen.

Telefone (MTP) haben keine Suche.

## Gesicherte Suchen

Das + neben der Lupe im Suchfeld (Suche sichern) behält die Suche in der Seitenleiste. Bamboo fragt nach einem Namen und schlägt Text und Ordner vor. Die Suche erscheint im Abschnitt „Suchen“ der Seitenleiste, und ein Klick führt sie im selben Ordner erneut aus. Gesichert werden nur Text und Ordner, die Ergebnisse werden also immer neu gezählt. Eine Suche auf einem Server merkt sich die Adresse des Ordners (Protokoll, Benutzer, Host, Port und Pfad), nie ein Passwort oder einen Schlüssel. Ein Klick verbindet zuerst mit dem Server, öffnet den Ordner und startet die Suche sofort; schlägt die Verbindung fehl, erscheint der Fehler wie beim normalen Öffnen des Ordners, und es startet keine Suche. Derselbe Text im selben Ordner auf zwei Servern sind zwei Suchen.

Mit Rechtsklick auf eine gesicherte Suche gibt es „In neuem Tab öffnen“, „Umbenennen“ und „Aus Suchen entfernen“; zum Umsortieren ziehen. Ist der Ordner nicht verfügbar, etwa weil eine Festplatte abgesteckt ist, erscheint die Suche abgeblendet. Der Abschnitt erscheint, sobald Sie eine Suche gesichert haben, und lässt sich unter Einstellungen > Seitenleiste ausblenden.
