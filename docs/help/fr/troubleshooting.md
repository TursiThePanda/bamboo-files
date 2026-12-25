# Problèmes et réponses

## macOS indique que Bamboo Files ne peut pas être ouvert

Bamboo Files n’est pas signé avec un certificat de développeur Apple payant, macOS le bloque donc la première fois. Ouvrez Réglages Système > Confidentialité et sécurité, faites défiler jusqu’au message concernant Bamboo Files et cliquez sur Ouvrir quand même. Cela n’est nécessaire qu’une fois ; les mises à jour s’ouvrent sans cette étape.

## macOS demande sans cesse si Bamboo Files peut ouvrir un dossier

macOS protège le Bureau, Documents, Téléchargements, iCloud Drive et les autres disques cloud, les disques réseau et les disques externes. Sans l’accès complet au disque, il demande la première fois que Bamboo Files ouvre chacun d’eux. Pour répondre une fois pour toutes, ouvrez Réglages > Général > Accès aux fichiers et cliquez sur Activer…, ou allez dans Réglages Système > Confidentialité et sécurité > Accès complet au disque et activez Bamboo Files. macOS peut vous demander de rouvrir Bamboo Files.

Avec l’accès complet au disque, Bamboo Files peut ouvrir tout ce que contient votre compte : ne l’activez que si vous lui faites confiance. L’app est signée avec son propre certificat, et non avec un certificat payant d’Apple. macOS la reconnaît grâce à lui : l’accès reste activé après une mise à jour, et un autre programme qui se ferait passer pour Bamboo Files ne l’obtient pas.

L’autorisation est conservée quand Bamboo Files se met à jour. Bamboo Files le propose une fois, au premier lancement.

## La corbeille semble vide ou indique qu’elle a besoin d’un accès

macOS ne montre la corbeille qu’aux apps disposant de l’accès complet au disque. Activez-le comme décrit ci-dessus et rouvrez la corbeille.

## Un partage réseau ne se reconnecte pas

Vérifiez que « Se connecter au lancement de Bamboo et se reconnecter après une suspension d’activité ou un changement de réseau » est activé pour le serveur (clic droit dessus dans la barre latérale > Modifier…). Bamboo ne se reconnecte que lorsqu’il est ouvert. Si le serveur est sur votre réseau domestique et que vous êtes ailleurs, un VPN doit d’abord être connecté.

## SFTP demande un mot de passe à chaque fois

Bamboo utilise le ssh du Mac. Configurez une clé (`ssh-keygen`, puis `ssh-copy-id user@host`) et ssh se connectera sans mot de passe, dans Bamboo comme dans Terminal. Un mot de passe enregistré dans la fenêtre de connexion est conservé dans le trousseau.

## FTPS refuse le certificat

Le Mac ne fait pas confiance à un NAS ou à un routeur qui a son propre certificat. Modifiez le serveur et cochez « Accepter un certificat autosigné ». Ne le faites que pour vos propres appareils.

## « Afficher dans le Finder » dans une autre app ouvre toujours le Finder

Après avoir activé « Ouvrir “Afficher dans le Finder” dans Bamboo Files », quittez puis rouvrez l’autre app. Les apps lisent le réglage à leur démarrage.

## Autre chose

Signalez-le sur <https://github.com/TursiThePanda/bamboo-files/issues> en indiquant ce que vous avez fait, ce qui s’est passé et la version affichée dans Bamboo Files > À propos de Bamboo Files.
