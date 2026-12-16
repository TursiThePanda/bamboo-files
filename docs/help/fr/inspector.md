# L’inspecteur

⌥⌘P affiche la sous-fenêtre d’aperçu à droite de la fenêtre. En haut se trouve un aperçu du fichier sélectionné. En dessous se trouve l’inspecteur : ce que Bamboo Files sait du fichier, réparti en sections. Cliquez sur le titre d’une section pour la replier ; Bamboo Files se souvient de celles que vous avez repliées.

Chaque modification faite ici (les autorisations, le groupe, Verrouillé, Masqué, Masquer l’extension) compte pour une étape dans Édition > Annuler (⌘Z).

## Général

Le dossier où se trouve le fichier, sa taille avec le nombre exact d’octets, les dates, la date de dernière ouverture et ses tags. Deux options : **Masquer l’extension** masque la partie du nom située après le point, et **Masqué** masque le fichier lui-même (⇧⌘. affiche les fichiers masqués).

Pour un dossier, Bamboo Files compte ce qu’il contient : le nombre d’éléments et la place qu’ils occupent. Un gros dossier demande un moment, et le nombre augmente au fil du comptage.

Pour un fichier venu d’internet ou de Mail, **Provenance** affiche l’adresse de téléchargement et la page qui y renvoyait, ainsi que l’app qui l’a enregistré et quand (Safari, Mail, Bamboo Files…), comme les informations du Finder. C’est affiché seulement, jamais modifié, et un fichier sans ces marques n’a pas cette ligne.

Avec plusieurs éléments sélectionnés, l’inspecteur indique leur nombre, leur taille totale (les dossiers sont comptés) et le dossier où ils se trouvent.

## Ouvrir avec

L’app qui ouvre le fichier. Choisissez-en une autre pour ouvrir le fichier avec elle, ou pour en faire l’app de tous les fichiers de ce type.

## Autorisations

Lecture, écriture et exécution pour le propriétaire, le groupe et tout le monde, sous forme de cases à cocher. La même chose en nombre : tapez 644 et appuyez sur Retour. Le groupe se choisit parmi les groupes dont vous faites partie. **Verrouillé** protège le fichier contre les modifications et contre la mise à la corbeille. Changer le propriétaire exige un administrateur, Bamboo Files se contente donc de l’afficher.

Sur les serveurs SFTP et FTP, les autorisations peuvent aussi être modifiées, si le serveur le permet.

## Détails selon le type de fichier

- Une image : ses dimensions en pixels, l’appareil et l’objectif, l’exposition, l’ouverture et la sensibilité ISO, la date de prise de vue et le lieu. Cliquez sur le lieu pour l’ouvrir dans Plans.
- Une vidéo ou un morceau : la durée, les dimensions de l’image, les codecs, le débit, le titre, l’artiste et l’album.
- Un PDF : les pages, le titre, l’auteur et la présence d’un mot de passe.
- Une app : la version, la version de macOS requise et les processeurs sur lesquels elle fonctionne.
- Un fichier texte : les lignes, les mots, l’encodage et les fins de ligne.

Les fichiers sur un serveur n’affichent que Général et Autorisations.

## Somme de contrôle

Une somme de contrôle est l’empreinte d’un fichier. Un site web en affiche souvent une à côté d’un téléchargement, pour que vous puissiez vérifier que le fichier est arrivé entier.

1. Choisissez l’algorithme indiqué par le site web : SHA-256, SHA-512, SHA-1 ou MD5.
2. Cliquez sur Calculer. Un gros fichier demande un moment ; Arrêter interrompt le calcul.
3. Collez la somme de contrôle du site web dans le champ situé sous le résultat. Bamboo Files indique si les deux correspondent.

Copier place le résultat dans le presse-papiers. MD5 et SHA-1 sont anciens : une correspondance montre que le fichier n’est pas endommagé, mais pas que personne ne l’a modifié volontairement. Utilisez SHA-256 quand le site web le fournit.

## Time Machine

Quand ce Mac est sauvegardé par Time Machine, l’inspecteur liste les versions antérieures du fichier ou du dossier sélectionné. Le disque de sauvegarde doit être connecté, et Bamboo Files a besoin de l’accès complet au disque (voir [Problèmes et réponses](troubleshooting.md)).

Cliquez sur Afficher les versions. Chaque version porte sa date et sa taille, et celle qui est égale au fichier dans son état actuel porte la mention Identique à l’actuel. Chaque version a trois petits boutons ; laissez le pointeur sur l’un d’eux pour voir son nom :

- **Ouvrir** affiche cette version sans rien modifier.
- **Restaurer comme copie** place l’ancienne version à côté du fichier, sous un nouveau nom.
- **Remplacer** met l’ancienne version à la place du fichier, après avoir demandé confirmation. Le fichier qui s’y trouvait va dans la corbeille.

Les deux peuvent être annulés avec ⌘Z. La restauration d’un gros dossier demande un moment ; Arrêter l’interrompt et supprime ce qui a déjà été écrit.

Clic droit sur un fichier ou un dossier de ce Mac > Afficher les versions précédentes ouvre le volet d’aperçu sur cet élément, section dépliée, et liste aussitôt les versions.
