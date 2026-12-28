# Serveurs et dossiers réseau

## Se connecter

Fichier > Se connecter au serveur… (⌘K), ou Se connecter au serveur… dans la section Serveurs de la barre latérale, ouvre la fenêtre de connexion. Choisissez le protocole, renseignez le serveur et le reste, puis cliquez sur Se connecter. Si « Enregistrer dans Serveurs dans la barre latérale » est coché, le serveur reste dans la barre latérale et un clic le reconnecte. Un nouveau serveur est enregistré une fois la connexion établie. Vous pouvez coller une adresse entière, comme smb://nas/photos, dans Serveur ; Bamboo Files en répartit les parties dans les bons champs. Le nom, l’icône et le groupe se trouvent sous Plus d’options. Cliquez avec le bouton droit sur un serveur enregistré pour le modifier, le renommer dans la barre latérale ou le supprimer.

Les mots de passe sont conservés dans votre trousseau de session, jamais dans un fichier.

Si vous changez l’hôte ou le protocole d’un serveur enregistré, Bamboo n’envoie pas l’ancien mot de passe vers le nouvel endroit : il l’oublie et en demande un nouveau à la prochaine connexion (ou vous en saisissez un dans la fenêtre de modification).

Vous pouvez aussi saisir une adresse dans la barre du chemin (⌘L) : `smb://nas.local/share`, `nfs://server/export`, `https://dav.example.com/files`, `sftp://user@host/folder`, `ftp://host/folder`, `s3://ACCESSKEY@endpoint/bucket`. Pour un serveur qui n’est pas encore enregistré, la fenêtre de connexion s’ouvre déjà remplie.

Les serveurs de votre réseau local qui s’annoncent (SMB, NFS, WebDAV, SFTP) apparaissent d’eux-mêmes dans la section Sur ce réseau, sous Serveurs. Un clic sur l’un d’eux le connecte ; macOS demande l’identifiant et le partage quand il en a besoin. Les partages connectés par le Finder ou une autre app se trouvent dans Serveurs jusqu’à leur déconnexion ; pour les garder, faites un clic droit et choisissez Ajouter aux serveurs….

## Icône, couleur et groupes

Dans la fenêtre de connexion, **Icône** choisit un symbole et une couleur pour le serveur ; « Par défaut selon le protocole » garde le symbole du protocole. Dès qu’il existe un groupe, **Groupe** y place le serveur. Les mêmes choix se trouvent dans Réglages > Serveurs, où vous créez, renommez, repliez et supprimez aussi les groupes, et dans la barre latérale : clic droit sur un serveur > Déplacer dans le groupe ; clic droit sur un groupe > Renommer ou Supprimer le groupe….

## SMB, NFS et WebDAV

Ils sont montés comme le fait Se connecter au serveur dans le Finder : le partage apparaît sous /Volumes et toutes les apps peuvent l’utiliser.

« Se connecter au lancement de Bamboo et se reconnecter après une suspension d’activité ou un changement de réseau » garde le partage monté tant que Bamboo Files est ouvert. Quand le Mac sort de veille ou change de réseau, Bamboo attend le réseau et remonte le partage. La barre latérale indique si un serveur est connecté, en cours de connexion ou injoignable. Si le serveur refuse le nom ou le mot de passe, Bamboo ne réessaie pas de lui-même, car beaucoup de serveurs bloquent un compte après plusieurs connexions refusées. Connectez-vous à la main ou modifiez le serveur, et cela reprend.

WebDAV passe par HTTPS. Pour un NAS domestique ou un serveur de test du réseau local qui ne gère pas HTTPS, activez « HTTP simple, sans TLS (serveurs de test sur le réseau local uniquement) » dans la fenêtre de connexion, ou saisissez dans la barre de chemin une adresse commençant par `http://` ou `webdav://` (`https://` et `davs://` le laissent désactivé). En HTTP simple, les fichiers circulent sans chiffrement, et avec la connexion Basic le mot de passe aussi : à utiliser uniquement sur un réseau de confiance. L’option est désactivée par défaut et n’est pas conservée quand vous changez de protocole. Si le serveur ne demande pas de connexion, laissez le nom d’utilisateur vide : Bamboo se connecte alors en invité. Un serveur qui exige une connexion le signale, et vous saisissez le nom d’utilisateur et le mot de passe.

## SFTP

Bamboo utilise le ssh du Mac, il fonctionne donc comme `ssh` dans Terminal : vos clés dans ~/.ssh, l’agent ssh, les alias de ~/.ssh/config (Host, User, Port, ProxyJump) et known_hosts. Le serveur peut être un alias de ~/.ssh/config. Un dossier vide ouvre votre dossier de départ sur le serveur.

Quand ssh a besoin d’un mot de passe ou de la phrase secrète d’une clé, Bamboo affiche sa propre fenêtre. Une question qui vient du serveur lui-même (par exemple un code à usage unique) porte le nom du serveur en titre, pour que vous sachiez que la réponse lui est envoyée. La première fois que vous vous connectez à un serveur, Bamboo affiche l’empreinte de sa clé et demande s’il faut lui faire confiance, comme le fait ssh.

## FTP et FTPS

Choisissez le chiffrement dans la fenêtre de connexion : aucun, TLS explicite (port 21) ou TLS implicite (port 990). Sans TLS, FTP envoie le mot de passe et les fichiers sans chiffrement. Laissez le nom d’utilisateur vide pour un FTP anonyme.

« Accepter un certificat autosigné » sert pour votre propre appareil sur le réseau local, comme un NAS ou un routeur avec son propre certificat. Sans cette option, un certificat auquel le Mac ne fait pas confiance est refusé.

À la première connexion, Bamboo Files affiche l’empreinte SHA-256 du certificat. Comparez-la avec celle qu’affiche votre appareil, puis cliquez sur Se connecter. Bamboo Files retient ce certificat et refuse la connexion si le serveur en présente un autre. Si l’appareil a vraiment reçu un nouveau certificat, modifiez le serveur et désactivez puis réactivez l’option.

## S3

Amazon S3 et les serveurs compatibles : MinIO, RustFS, Garage, Ceph, Backblaze B2, Wasabi et d’autres. Saisissez le point de terminaison comme serveur (`s3.amazonaws.com` pour Amazon), la clé d’accès et la clé secrète, ainsi que la région si votre fournisseur en demande une. Laissez le bucket vide pour voir tous les buckets.

Au niveau supérieur, Nouveau dossier crée un bucket. Bamboo demande d’abord son nom, car S3 ne peut pas renommer un bucket. Les gros fichiers sont envoyés en plusieurs parties. La classe de stockage des nouveaux fichiers se choisit pour chaque serveur, sous Plus d’options dans la fenêtre de connexion.

## Travailler avec les fichiers des serveurs

SFTP, FTP et S3 sont parcourus par Bamboo lui-même, les autres apps ne les voient donc pas comme des disques. Dans Bamboo, ils fonctionnent comme n’importe quel dossier : copier, coller et faire glisser des fichiers vers l’intérieur ou l’extérieur, renommer, créer des dossiers, supprimer. Les transferts passent par la même file d’attente que les copies locales, avec progression, pause et arrêt.

La suppression sur un serveur est définitive ; Bamboo demande d’abord.

Ouvrir un fichier le télécharge d’abord dans une copie locale. Quand vous l’enregistrez dans l’app où vous l’avez modifié, Bamboo le renvoie au serveur. Si quelqu’un a modifié le fichier sur le serveur entre-temps, Bamboo demande s’il faut envoyer votre version. Réglages > Serveurs désactive ce comportement. Si les modifications n’arrivent pas sur le serveur avant que vous quittiez, votre version reste sur ce Mac et Bamboo propose de l’envoyer au prochain lancement. Bamboo garde jusqu’à 1 Go environ de ces copies et supprime les plus anciennement utilisées, jamais une copie dont les modifications ne sont pas sur le serveur.

Les fichiers téléchargés depuis un serveur reçoivent la même marque de quarantaine que les téléchargements de Safari, pour que macOS vérifie une app ou un script avant son exécution.
