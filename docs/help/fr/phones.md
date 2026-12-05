# Téléphones Android

Bamboo Files ouvre un téléphone Android branché en USB comme un disque. Il inclut la partie téléphone de [Droidmount](<https://github.com/TursiThePanda/droidmount>), il n’y a donc rien d’autre à installer que macFUSE.

## Configuration

Un Mac ne peut pas lire seul les fichiers d’un téléphone Android : Android les partage via MTP, que macOS ne comprend pas. Bamboo Files transforme le téléphone en disque grâce à macFUSE, un module gratuit qui permet aux apps d’afficher d’autres types de disques. De nombreuses apps l’utilisent pour des disques cloud et réseau.

La première fois que vous branchez un téléphone, Bamboo Files propose la configuration. Vous pouvez aussi l’ouvrir dans Réglages > Général > Téléphones Android > Configurer…

1. Cliquez sur Installer macFUSE. Bamboo Files télécharge le programme d’installation officiel, vérifie que son développeur l’a signé et qu’Apple l’a vérifié, puis l’ouvre. Le programme d’installation demande votre mot de passe une fois.
2. Cliquez sur Ouvrir Réglages Système. Affichez la liste par catégorie, cliquez sur ⓘ à côté d’Extensions de système de fichiers et activez macFUSE et macFUSE (local).

Quand les deux étapes affichent une coche, branchez le téléphone. Si vous cliquez sur Pas maintenant, Bamboo Files ne propose plus la configuration de lui-même et fonctionne comme avant, simplement sans les téléphones.

macFUSE peut être supprimé à tout moment avec son propre programme de désinstallation, dans /Library/Filesystems/macfuse.fs/Contents/Resources.

## Réglages

Dans Réglages > Général > Téléphones Android :

- **Ouvrir les téléphones Android branchés en USB** active ou désactive toute la fonction.
- **Même quand Bamboo Files est fermé** garde un petit assistant, Bamboo Phones, en arrière-plan, pour qu’un téléphone s’ouvre dans le Finder et les autres apps même quand Bamboo Files est fermé. Il démarre à l’ouverture de votre session. macOS le liste dans Réglages Système > Général > Ouverture et extensions, sous Autoriser en arrière-plan. Interrupteur désactivé, les téléphones ne s’ouvrent que lorsque Bamboo Files est ouvert. Cela ne fonctionne que pour la copie de Bamboo Files dans le dossier Applications, afin qu’une copie ouverte depuis l’image disque ou depuis Téléchargements ne démarre pas à chaque ouverture de session.

Si Droidmount lui-même est lancé, Bamboo Files lui laisse les téléphones.

## Brancher un téléphone

1. Branchez le téléphone et déverrouillez-le. Android ne partage ses fichiers que lorsque le téléphone est déverrouillé.
2. Dans la notification USB du téléphone, choisissez Transfert de fichiers.
3. Le téléphone apparaît sous Ce Mac dans la barre latérale, avec une icône de téléphone et un bouton d’éjection.

Un téléphone branché en Transfert de fichiers mais pas ouvert apparaît en gris. Cliquez dessus pour savoir pourquoi : macFUSE n’est pas configuré, le téléphone est verrouillé ou il a été éjecté. Après une éjection, débranchez le téléphone et rebranchez-le pour l’ouvrir à nouveau.

## Copier

Copiez et déplacez des fichiers vers et depuis le téléphone comme avec n’importe quel dossier : faites-les glisser, utilisez F5 et F6 entre deux sous-fenêtres, ou déposez-les sur le téléphone dans la barre latérale. Un téléphone ne conserve que le contenu d’un fichier : les tags, les commentaires du Finder et les autorisations ne sont donc pas copiés. Les copies depuis le téléphone conservent la date du fichier.

La vitesse dépend du téléphone et du câble. Un câble USB 2 donne environ 5 à 20 Mo/s.

Si un fichier ne peut pas être envoyé (le téléphone était verrouillé, son stockage est plein, le câble s’est débranché), rien n’est perdu : une copie est conservée, et une notification le signale. Cliquez avec le bouton droit sur le téléphone dans la barre latérale et choisissez Afficher les fichiers non envoyés.

## Modifications faites sur le téléphone

Le téléphone ne prévient pas le Mac quand ses fichiers changent. Bamboo vérifie un dossier ouvert du téléphone toutes les quelques secondes, ce qui détecte les modifications faites depuis ce Mac. Le système de fichiers du téléphone garde la liste d’un dossier une fois qu’il l’a lue. Une photo prise avec le téléphone pendant qu’il est branché peut donc n’apparaître qu’après avoir rebranché le téléphone.

## Éjecter

Cliquez sur le bouton d’éjection à côté du téléphone, ou cliquez dessus avec le bouton droit et choisissez Éjecter. Bamboo n’éjecte pas le téléphone tant qu’il copie encore vers ou depuis celui-ci. Le téléphone reste éjecté jusqu’à ce que vous le débranchiez et le rebranchiez.
