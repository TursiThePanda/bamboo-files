# Android-Telefone

Bamboo Files öffnet ein per USB angeschlossenes Android-Telefon wie ein Volume. Es enthält den Telefon-Teil von [Droidmount](<https://github.com/TursiThePanda/droidmount>), sodass außer macFUSE nichts weiter installiert werden muss.

## Einrichten

Ein Mac kann die Dateien eines Android-Telefons nicht von sich aus lesen: Android teilt sie über MTP, das macOS nicht versteht. Bamboo Files macht das Telefon mithilfe von macFUSE zu einem Volume. macFUSE ist eine kostenlose Erweiterung, mit der Apps andere Arten von Volumes anzeigen können. Viele Apps nutzen sie für Cloud- und Netzlaufwerke.

Wenn Sie zum ersten Mal ein Telefon anschließen, bietet Bamboo Files die Einrichtung an. Sie können sie auch unter „Einstellungen > Allgemein > Android-Telefone > Einrichten …“ öffnen.

1. Klicken Sie auf „macFUSE installieren“. Bamboo Files lädt das offizielle Installationsprogramm, prüft, dass sein Entwickler es signiert und Apple es geprüft hat, und öffnet es. Das Installationsprogramm fragt einmal nach Ihrem Passwort.
2. Klicken Sie auf „Systemeinstellungen öffnen“. Stellen Sie die Liste auf „Nach Kategorie“ um, klicken Sie neben „Dateisystemerweiterungen“ auf ⓘ und aktivieren Sie „macFUSE“ und „macFUSE (local)“.

Wenn beide Schritte ein Häkchen zeigen, schließen Sie das Telefon an. Wenn Sie auf „Nicht jetzt“ klicken, bietet Bamboo Files die Einrichtung nicht mehr von sich aus an und funktioniert wie bisher, nur ohne Telefone.

macFUSE lässt sich jederzeit mit seinem eigenen Deinstallationsprogramm entfernen, das in /Library/Filesystems/macfuse.fs/Contents/Resources liegt.

## Einstellungen

Unter „Einstellungen > Allgemein > Android-Telefone“:

- **Per USB angeschlossene Android-Telefone öffnen** schaltet die ganze Funktion ein oder aus.
- **Auch wenn Bamboo Files geschlossen ist** lässt ein kleines Hilfsprogramm, Bamboo Phones, im Hintergrund laufen, sodass sich ein Telefon auch bei geschlossenem Bamboo Files im Finder und in anderen Apps öffnet. Es startet, wenn Sie sich anmelden. macOS führt es in „Systemeinstellungen > Allgemein > Anmeldeobjekte & Erweiterungen“ unter „Im Hintergrund erlauben“ auf. Ist der Schalter aus, öffnen sich Telefone nur, solange Bamboo Files geöffnet ist. Das funktioniert nur für die Kopie von Bamboo Files im Ordner „Programme“, damit nicht eine aus dem Disk-Image oder aus „Downloads“ geöffnete Kopie bei jeder Anmeldung startet.

Wenn Droidmount selbst läuft, überlässt Bamboo Files ihm die Telefone.

## Anschließen

1. Schließen Sie das Telefon an und entsperren Sie es. Android teilt seine Dateien nur, solange das Telefon entsperrt ist.
2. Wählen Sie in der USB-Mitteilung des Telefons „Dateiübertragung“.
3. Das Telefon erscheint in der Seitenleiste unter „Dieser Mac“, mit einem Telefonsymbol und einer Auswurftaste.

Ein Telefon, das für die Dateiübertragung angeschlossen, aber nicht geöffnet ist, wird grau angezeigt. Klicken Sie darauf, um den Grund zu sehen: macFUSE ist nicht eingerichtet, das Telefon ist gesperrt oder es wurde ausgeworfen. Trennen Sie das Telefon nach dem Auswerfen und schließen Sie es erneut an, um es wieder zu öffnen.

## Kopieren

Kopieren und bewegen Sie Dateien auf das und vom Telefon wie bei jedem Ordner: Ziehen Sie sie, verwenden Sie F5 und F6 zwischen zwei Bereichen oder legen Sie sie auf dem Telefon in der Seitenleiste ab. Ein Telefon speichert nur den Inhalt einer Datei, deshalb werden Tags, Finder-Kommentare und Zugriffsrechte nicht dorthin kopiert. Kopien vom Telefon behalten das Datum der Datei.

Die Geschwindigkeit hängt vom Telefon und vom Kabel ab. Ein USB 2-Kabel schafft etwa 5 bis 20 MB/s.

Wenn eine Datei nicht gesendet werden kann (das Telefon war gesperrt, sein Speicher ist voll, das Kabel wurde abgezogen), geht nichts verloren: Eine Kopie wird aufbewahrt, und eine Mitteilung weist darauf hin. Klicken Sie das Telefon in der Seitenleiste mit der rechten Maustaste an und wählen Sie „Nicht gesendete Dateien zeigen“.

## Änderungen auf dem Telefon

Das Telefon meldet dem Mac nicht, wenn sich seine Dateien ändern. Bamboo prüft einen geöffneten Ordner des Telefons alle paar Sekunden und erkennt so Änderungen, die von diesem Mac aus gemacht wurden. Das Dateisystem des Telefons behält die Liste eines Ordners, sobald es sie gelesen hat. Ein Foto, das Sie mit dem Telefon aufnehmen, während es angeschlossen ist, erscheint deshalb eventuell erst, nachdem das Telefon erneut angeschlossen wurde.

## Auswerfen

Klicken Sie auf die Auswurftaste neben dem Telefon, oder klicken Sie es mit der rechten Maustaste an und wählen Sie „Auswerfen“. Solange Bamboo noch auf das oder vom Telefon kopiert, wirft es das Telefon nicht aus. Das Telefon bleibt ausgeworfen, bis Sie es trennen und erneut anschließen.
