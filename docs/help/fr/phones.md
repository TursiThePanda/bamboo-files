# Téléphones Android

Bamboo Files ouvre un téléphone Android branché en USB. Un Mac ne peut pas lire seul les fichiers d’un téléphone Android : Android les partage via MTP, que macOS ne comprend pas. Bamboo Files ouvre le téléphone de l’une de ces deux façons :

- **Dans Bamboo Files.** Bamboo communique lui-même avec le téléphone. Il n’y a rien d’autre à installer, mais seul Bamboo Files voit le téléphone ; le Finder et les autres apps ne le voient pas.
- **Comme disque.** Le téléphone devient un disque, comme une clé USB, que le Finder et les autres apps voient aussi. Il faut pour cela macFUSE, un module gratuit qui permet aux apps d’afficher d’autres types de disques. Bamboo Files inclut à cet effet la partie téléphone de [Droidmount](<https://github.com/TursiThePanda/droidmount>). Si Droidmount lui-même est lancé, Bamboo Files lui laisse le disque.

Une seule app à la fois peut utiliser un téléphone. Quand le téléphone peut s’ouvrir comme disque, c’est le disque qui l’emporte : Bamboo Files libère le téléphone dès que le disque est prêt, et un onglet qui affichait le téléphone passe au même dossier sur le disque.

## Brancher un téléphone

1. Branchez le téléphone et déverrouillez-le. Android ne partage ses fichiers que lorsque le téléphone est déverrouillé.
2. Dans la notification USB du téléphone, choisissez Transfert de fichiers.
3. Le téléphone apparaît sous Ce Mac dans la barre latérale, avec une icône de téléphone et son nom. Cliquez dessus pour l’ouvrir.

Tant que Bamboo Files utilise le téléphone, celui-ci a un bouton d’éjection.

Si le téléphone est réglé pour s’ouvrir comme disque, il apparaît en gris jusqu’à ce que le disque soit prêt, ce qui peut prendre jusqu’à une minute. Cliquez dessus pour savoir pourquoi il attend, ou choisissez Parcourir dans Bamboo Files pour l’ouvrir tout de suite. Bamboo Files garde alors le téléphone jusqu’à ce que vous l’éjectiez ou le débranchiez, et le disque ne s’ouvre pas entre-temps.

Si le téléphone ne s’ouvre pas, vérifiez qu’il est déverrouillé et réglé sur Transfert de fichiers, et qu’aucune autre app ne l’utilise (Android File Transfer, OpenMTP, ou Droidmount avec le téléphone déjà ouvert comme disque).

## Configurer le disque (facultatif)

Pour ouvrir les téléphones comme disque, ouvrez Réglages > Téléphones > Téléphones Android > Configurer…

1. Cliquez sur Installer macFUSE. Bamboo Files télécharge le programme d’installation officiel, vérifie que son développeur l’a signé et qu’Apple l’a vérifié, puis l’ouvre. Le programme d’installation demande votre mot de passe une fois.
2. Cliquez sur Ouvrir Réglages Système. Affichez la liste par catégorie, cliquez sur ⓘ à côté d’Extensions de système de fichiers et activez macFUSE et macFUSE (local).

Quand les deux étapes affichent une coche, branchez le téléphone. Sans macFUSE, les téléphones s’ouvrent toujours dans Bamboo Files.

macFUSE peut être supprimé à tout moment avec son propre programme de désinstallation, dans /Library/Filesystems/macfuse.fs/Contents/Resources.

## Réglages

Dans Réglages > Téléphones > Téléphones Android :

- **Ouvrir les téléphones Android comme disque** active ou désactive le disque. Désactivé, les téléphones s’ouvrent dans Bamboo Files.
- **Même quand Bamboo Files est fermé** garde un petit assistant, Bamboo Phones, en arrière-plan, pour qu’un téléphone s’ouvre comme disque dans le Finder et les autres apps même quand Bamboo Files est fermé. Il démarre à l’ouverture de votre session. macOS le liste dans Réglages Système > Général > Ouverture et extensions, sous Autoriser en arrière-plan. Interrupteur désactivé, les téléphones ne s’ouvrent comme disque que lorsque Bamboo Files est ouvert. Cela ne fonctionne que pour la copie de Bamboo Files dans le dossier Applications, afin qu’une copie ouverte depuis l’image disque ou depuis Téléchargements ne démarre pas à chaque ouverture de session.

## Copier

Copiez et déplacez des fichiers vers et depuis le téléphone comme avec n’importe quel dossier : faites-les glisser, utilisez F5 et F6 entre deux sous-fenêtres, ou déposez-les sur le téléphone dans la barre latérale. Un téléphone ne conserve que le contenu d’un fichier : les tags, les commentaires du Finder et les autorisations ne sont donc pas copiés. Le téléphone n’a pas de corbeille : les fichiers supprimés sont définitivement perdus, et Bamboo Files le signale avant de les supprimer. Pour Android, Report.txt et report.txt sont le même nom : Bamboo Files ne copie donc pas un fichier sur un autre dont le nom ne diffère que par les majuscules. Il s’arrête et le signale.

La vitesse dépend du téléphone et du câble. Un câble USB 2 donne environ 5 à 20 Mo/s.

Quand le téléphone est ouvert comme disque et qu’un fichier ne peut pas être envoyé (le téléphone était verrouillé, son stockage est plein, le câble s’est débranché), rien n’est perdu : une copie est conservée, et une notification le signale. Cliquez avec le bouton droit sur le téléphone dans la barre latérale et choisissez Afficher les fichiers non envoyés.

## Miniatures

Quand Bamboo Files affiche le téléphone lui-même (et non comme un disque), les photos et les vidéos montrent une petite image à la place de l'icône du fichier, à partir d'une taille d'icône de 32 points, dans la liste comme dans la vue Icônes.

- **Photos** (JPG, PNG, GIF, BMP, WebP, HEIC, HEIF, DNG) : elles montrent la petite image que le téléphone garde pour elles.
- **Vidéos** (MP4, M4V, MOV, 3GP) : elles montrent une image extraite. Bamboo Files ne lit que les quelques parties de la vidéo dont il a besoin, jamais le fichier entier.

Seules les lignes visibles reçoivent une miniature, un instant après la fin du défilement, et une miniature qui ne se charge pas est essayée une fois de plus. Elles attendent pendant une copie vers le téléphone ou depuis lui, et tout ce que vous demandez (ouvrir un dossier, copier) passe en premier.

Certains fichiers gardent leur icône : les autres types de vidéo (MKV, WebM, AVI), les fichiers pour lesquels le téléphone n'a pas de petite image, les fichiers abîmés et les vidéos trop grosses ou trop lentes à lire. Un téléphone verrouillé ou débranché n'affiche que des icônes.

Les petites images sont conservées sur le Mac, dans ~/Library/Caches/cz.red-panda.bamboo/phone-thumbs, jusqu'à 200 Mo ; les plus anciennes sont supprimées en premier. Elles montrent le contenu de vos photos. Pour toutes les supprimer, choisissez Réglages > Téléphones > Supprimer les miniatures du téléphone.

## Modifications faites sur le téléphone

Le téléphone ne prévient pas le Mac quand ses fichiers changent. Dans Bamboo Files, actualisez le dossier (⌘R) pour voir une photo prise avec le téléphone pendant qu’il est branché.

Sur le disque, Bamboo vérifie un dossier ouvert du téléphone toutes les quelques secondes, ce qui détecte les modifications faites depuis ce Mac. Le système de fichiers du téléphone garde la liste d’un dossier une fois qu’il l’a lue. Une photo prise avec le téléphone pendant qu’il est branché peut donc n’apparaître qu’après avoir rebranché le téléphone.

## Éjecter

Cliquez sur le bouton d’éjection à côté du téléphone, ou cliquez dessus avec le bouton droit et choisissez Éjecter. Bamboo n’éjecte pas le téléphone tant qu’il copie encore vers ou depuis celui-ci.

Si le téléphone était ouvert dans Bamboo Files, ses onglets passent à votre dossier de départ, et un clic sur le téléphone le rouvre. Un disque reste éjecté jusqu’à ce que vous débranchiez le téléphone et le rebranchiez.

Quand aucun onglet n’affiche le téléphone pendant 30 secondes, Bamboo Files le libère de lui-même, pour qu’une autre app puisse l’utiliser.
