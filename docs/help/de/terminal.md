# Im Terminal öffnen

„Ablage > Im Terminal öffnen“ (⇧⌘T) oder ein Rechtsklick auf einen Ordner öffnet ein neues Terminalfenster in diesem Ordner. Ist nichts ausgewählt, öffnet es den Ordner, in dem Sie sich befinden.

Auf einem SFTP-Server öffnet es eine ssh-Sitzung zu diesem Server, bereits in diesem Ordner. Es nutzt das ssh des Mac, deshalb funktionieren Ihre Schlüssel und ~/.ssh/config, und ein Passwort wird im Terminal abgefragt. FTP und S3 haben keine Shell, deshalb wird der Befehl dort nicht angeboten.

Die Einstellung „‚Im Terminal öffnen‘ nutzt“ unter „Einstellungen > Allgemein“ wählt die App. Standard ist das Terminal des Mac. Das Menü listet die installierten Terminals auf, die einen Ordner öffnen können, etwa Ghostty, iTerm, Warp, WezTerm, kitty, Alacritty, Hyper und Rio.
