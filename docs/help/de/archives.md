# Archive

## Entpacken

Rechtsklick auf ein Archiv > „Hier entpacken“, oder mit zwei Bereichen „In anderen Bereich entpacken“. Ist „Doppelklick auf ein Archiv entpackt es“ in „Einstellungen > Archive“ eingeschaltet, macht ein Doppelklick dasselbe.

Bamboo entpackt ZIP, tar (gz, bz2, xz), 7z, RAR, xar und cpio, auch verschlüsselte und aufgeteilte Archive. Eine einzeln komprimierte Datei (`log.txt.gz`, auch bz2 und xz) wird zu dieser Datei entpackt. Öffnen Sie bei einem aufgeteilten Archiv den ersten Teil (`name.7z.001`); Bamboo liest den ganzen Satz. Ein Archiv mit einem Objekt ergibt beim Entpacken dieses Objekt; mehrere Objekte kommen in einen Ordner mit dem Namen des Archivs.

Bei einem verschlüsselten Archiv fragt Bamboo nach dem Passwort und fragt erneut, wenn es falsch war.

## Komprimieren

Rechtsklick > „Als ZIP komprimieren“ erzeugt ein Archiv in dem Format, das in „Einstellungen > Archive“ gewählt ist. Der Name des Befehls nennt es. „Mit Optionen komprimieren …“ öffnet einen Dialog mit Format, Passwort (zweimal eingegeben) und Aufteilen in Teile. Objekte mit gleichem Namen aus verschiedenen Ordnern kommen alle hinein; das zweite wird nummeriert, zum Beispiel report 2.pdf.

- ZIP behält macOS-Details wie Tags und lässt sich überall öffnen.
- 7z und tar.xz erzeugen die kleinsten Dateien.
- Ein Passwort verschlüsselt ZIP und 7z mit AES-256. Bei 7z legt „Einstellungen > Archive“ fest, ob auch die Dateinamen verborgen werden.
- Links werden in jedem Format als Links gespeichert, nicht als die Dateien, auf die sie zeigen.
- Aufteilen (7z und ZIP) zerlegt das Archiv in Teile einer bestimmten Größe oder in eine Anzahl Teile.

Bamboo kann keine RAR-Archive erzeugen. Dafür braucht man das kostenpflichtige Programm von RARLAB.

## Passwörter

Ist „Archivpasswörter im Schlüsselbund sichern“ eingeschaltet, wird ein Passwort, das funktioniert hat, gesichert und beim nächsten Mal zuerst probiert. „Gesicherte Passwörter vergessen“ entfernt sie alle.

7z, RAR und verschlüsselte Archive verarbeitet 7-Zip, das in der App enthalten ist.
