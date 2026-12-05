# Ouvrir dans Terminal

Fichier > Ouvrir dans Terminal (⇧⌘T), ou un clic droit sur un dossier, ouvre une nouvelle fenêtre de terminal dans ce dossier. Si rien n’est sélectionné, il ouvre le dossier où vous êtes.

Sur un serveur SFTP, il ouvre une session ssh vers ce serveur, déjà dans ce dossier. Il utilise le ssh du Mac : vos clés et ~/.ssh/config fonctionnent, et le mot de passe est demandé dans le terminal. FTP et S3 n’ont pas de shell, la commande n’y est donc pas proposée.

L’app se choisit dans Réglages > Général, avec le réglage « “Ouvrir dans Terminal” utilise ». Par défaut, c’est l’app Terminal du Mac. Le menu liste les terminaux installés capables d’ouvrir un dossier, comme Ghostty, iTerm, Warp, WezTerm, kitty, Alacritty, Hyper et Rio.
