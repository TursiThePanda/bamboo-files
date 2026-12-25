# Android-Telefone

Bamboo Files öffnet ein per USB angeschlossenes Android-Telefon. Ein Mac kann die Dateien eines Android-Telefons nicht von sich aus lesen: Android teilt sie über MTP, das macOS nicht versteht. Bamboo Files öffnet das Telefon auf eine von zwei Arten:

- **In Bamboo Files.** Bamboo spricht selbst mit dem Telefon. Es muss nichts weiter installiert werden, aber nur Bamboo Files sieht das Telefon, der Finder und andere Apps nicht.
- **Als Volume.** Das Telefon wird zu einem Volume wie ein USB-Stick, das auch der Finder und andere Apps sehen. Dafür ist macFUSE nötig, eine kostenlose Erweiterung, mit der Apps andere Arten von Volumes anzeigen können. Bamboo Files enthält dazu den Telefon-Teil von [Droidmount](<https://github.com/TursiThePanda/droidmount>). Wenn Droidmount selbst läuft, überlässt Bamboo Files ihm das Volume.

Ein Telefon kann immer nur von einer App verwendet werden. Wenn sich das Telefon als Volume öffnen kann, hat das Volume Vorrang: Bamboo Files gibt das Telefon frei, sobald das Volume bereit ist, und ein Tab, der das Telefon gezeigt hat, wechselt in denselben Ordner auf dem Volume.

## Anschließen

1. Schließen Sie das Telefon an und entsperren Sie es. Android teilt seine Dateien nur, solange das Telefon entsperrt ist.
2. Wählen Sie in der USB-Mitteilung des Telefons „Dateiübertragung“.
3. Das Telefon erscheint in der Seitenleiste unter „Dieser Mac“, mit einem Telefonsymbol und seinem Namen. Klicken Sie darauf, um es zu öffnen.

Solange Bamboo Files das Telefon verwendet, hat es eine Auswurftaste.

Ist das Telefon so eingestellt, dass es sich als Volume öffnet, wird es grau angezeigt, bis das Volume bereit ist. Das kann bis zu einer Minute dauern. Klicken Sie darauf, um zu sehen, worauf es wartet, oder wählen Sie „In Bamboo Files durchsuchen“, um es sofort zu öffnen. Bamboo Files behält das Telefon dann, bis Sie es auswerfen oder trennen, und das Volume öffnet sich so lange nicht.

Wenn sich das Telefon nicht öffnet, prüfen Sie, ob es entsperrt und auf „Dateiübertragung“ eingestellt ist und ob keine andere App es verwendet (Android File Transfer, OpenMTP oder Droidmount, wenn es das Telefon bereits als Volume geöffnet hat).

## Volume einrichten (optional)

Um Telefone als Volume zu öffnen, öffnen Sie „Einstellungen > Telefone > Android-Telefone > Einrichten …“.

1. Klicken Sie auf „macFUSE installieren“. Bamboo Files lädt das offizielle Installationsprogramm, prüft, dass sein Entwickler es signiert und Apple es geprüft hat, und öffnet es. Das Installationsprogramm fragt einmal nach Ihrem Passwort.
2. Klicken Sie auf „Systemeinstellungen öffnen“. Stellen Sie die Liste auf „Nach Kategorie“ um, klicken Sie neben „Dateisystemerweiterungen“ auf ⓘ und aktivieren Sie „macFUSE“ und „macFUSE (local)“.

Wenn beide Schritte ein Häkchen zeigen, schließen Sie das Telefon an. Ohne macFUSE öffnen sich Telefone weiterhin in Bamboo Files.

macFUSE lässt sich jederzeit mit seinem eigenen Deinstallationsprogramm entfernen, das in /Library/Filesystems/macfuse.fs/Contents/Resources liegt.

## Einstellungen

Unter „Einstellungen > Telefone > Android-Telefone“:

- **Android-Telefone als Volume öffnen** schaltet das Volume ein oder aus. Ist es aus, öffnen sich Telefone in Bamboo Files.
- **Auch wenn Bamboo Files geschlossen ist** lässt ein kleines Hilfsprogramm, Bamboo Phones, im Hintergrund laufen, sodass sich ein Telefon auch bei geschlossenem Bamboo Files als Volume im Finder und in anderen Apps öffnet. Es startet, wenn Sie sich anmelden. macOS führt es in „Systemeinstellungen > Allgemein > Anmeldeobjekte & Erweiterungen“ unter „Im Hintergrund erlauben“ auf. Ist der Schalter aus, öffnen sich Telefone nur als Volume, solange Bamboo Files geöffnet ist. Das funktioniert nur für die Kopie von Bamboo Files im Ordner „Programme“, damit nicht eine aus dem Disk-Image oder aus „Downloads“ geöffnete Kopie bei jeder Anmeldung startet.

## Kopieren

Kopieren und bewegen Sie Dateien auf das und vom Telefon wie bei jedem Ordner: Ziehen Sie sie, verwenden Sie F5 und F6 zwischen zwei Bereichen oder legen Sie sie auf dem Telefon in der Seitenleiste ab. Ein Telefon speichert nur den Inhalt einer Datei, deshalb werden Tags, Finder-Kommentare und Zugriffsrechte nicht dorthin kopiert. Das Telefon hat keinen Papierkorb: Gelöschte Dateien sind endgültig weg, und Bamboo Files weist vor dem Löschen darauf hin. Für Android sind Report.txt und report.txt derselbe Name. Bamboo Files kopiert deshalb keine Datei über eine andere, deren Name sich nur in der Groß- und Kleinschreibung unterscheidet, sondern hält an und meldet es.

Die Geschwindigkeit hängt vom Telefon und vom Kabel ab. Ein USB 2-Kabel schafft etwa 5 bis 20 MB/s.

Wenn das Telefon als Volume geöffnet ist und eine Datei nicht gesendet werden kann (das Telefon war gesperrt, sein Speicher ist voll, das Kabel wurde abgezogen), geht nichts verloren: Eine Kopie wird aufbewahrt, und eine Mitteilung weist darauf hin. Klicken Sie das Telefon in der Seitenleiste mit der rechten Maustaste an und wählen Sie „Nicht gesendete Dateien zeigen“.

## Vorschaubilder

Zeigt Bamboo Files das Telefon selbst (nicht als Volume), haben Fotos und Videos ein kleines Bild statt des Dateisymbols, ab einer Symbolgröße von 32 Punkten in der Liste und in der Symbolansicht.

- **Fotos** (JPG, PNG, GIF, BMP, WebP, HEIC, HEIF, DNG) zeigen das kleine Bild, das das Telefon für sie bereithält.
- **Videos** (MP4, M4V, MOV, 3GP) zeigen ein Einzelbild. Bamboo Files liest nur die wenigen Teile des Videos, die es braucht, nie die ganze Datei.

Nur die Zeilen, die Sie sehen, bekommen ein Bild, einen Moment nachdem Sie aufgehört haben zu scrollen; ein Bild, das nicht lädt, wird noch einmal versucht. Beim Kopieren auf das Telefon oder davon warten sie, und alles, was Sie anfordern (einen Ordner öffnen, kopieren), geht vor.

Manche Dateien behalten ihr Symbol: andere Videoformate (MKV, WebM, AVI), Dateien, für die das Telefon kein kleines Bild hat, beschädigte Dateien und Videos, die zu groß oder zu langsam zum schnellen Lesen sind. Ein gesperrtes oder getrenntes Telefon zeigt nur Symbole.

Die kleinen Bilder liegen auf dem Mac in ~/Library/Caches/cz.red-panda.bamboo/phone-thumbs, höchstens 200 MB; die ältesten werden zuerst gelöscht. Sie zeigen, was auf Ihren Fotos zu sehen ist. Alle löschen Sie in Einstellungen > Telefone > Telefon-Vorschaubilder löschen.

## Änderungen auf dem Telefon

Das Telefon meldet dem Mac nicht, wenn sich seine Dateien ändern. Laden Sie in Bamboo Files den Ordner neu (⌘R), um ein Foto zu sehen, das Sie mit dem Telefon aufgenommen haben, während es angeschlossen ist.

Auf dem Volume prüft Bamboo einen geöffneten Ordner des Telefons alle paar Sekunden und erkennt so Änderungen, die von diesem Mac aus gemacht wurden. Das Dateisystem des Telefons behält die Liste eines Ordners, sobald es sie gelesen hat. Ein Foto, das Sie mit dem Telefon aufnehmen, während es angeschlossen ist, erscheint deshalb eventuell erst, nachdem das Telefon erneut angeschlossen wurde.

## Auswerfen

Klicken Sie auf die Auswurftaste neben dem Telefon, oder klicken Sie es mit der rechten Maustaste an und wählen Sie „Auswerfen“. Solange Bamboo noch auf das oder vom Telefon kopiert, wirft es das Telefon nicht aus.

War das Telefon in Bamboo Files geöffnet, wechseln seine Tabs in Ihren Benutzerordner, und ein Klick auf das Telefon öffnet es wieder. Ein Volume bleibt ausgeworfen, bis Sie das Telefon trennen und erneut anschließen.

Wenn 30 Sekunden lang kein Tab das Telefon zeigt, gibt Bamboo Files es von selbst frei, damit eine andere App es verwenden kann.
