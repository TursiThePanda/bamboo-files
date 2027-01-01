# Travailler avec les fichiers

## Copier, déplacer et coller

Copiez avec ⌘C et collez avec ⌘V. Pour déplacer au lieu de copier, utilisez ⌥⌘V (Déplacer ici) là où vous colleriez, ou coupez d’abord avec ⌘X. Le glisser-déposer fonctionne dans Bamboo Files et depuis ou vers d’autres apps. Avec deux sous-fenêtres, F5 copie la sélection dans l’autre sous-fenêtre et F6 l’y déplace.

Les copies et les déplacements passent par une file d’attente en bas de la fenêtre. Elle affiche la progression et la vitesse, et propose des boutons pour suspendre et arrêter. Une seule tâche s’exécute à la fois, pour que deux copies ne se disputent pas un disque ; seuls l’ouverture et l’enregistrement d’un fichier sur un serveur ne l’attendent pas. Une copie reçoit son nom quand elle est complète ; d’ici là, c’est un fichier masqué. Une copie sur le même disque APFS crée un clone, instantané et sans espace supplémentaire.

Quand un élément du même nom existe déjà, Bamboo demande : **Remplacer**, **Ignorer** ou **Conserver les deux**. Si deux dossiers portent le même nom, **Fusionner** est aussi proposé : il garde ce qui n’est que dans le dossier existant, alors que Remplacer met tout le dossier existant à la corbeille. Ignorer est proposé si plusieurs éléments sont copiés, y compris à l’intérieur du seul dossier que vous fusionnez. La fenêtre montre les deux éléments côte à côte : aperçu, taille et date de chacun, le plus récent et le plus grand étant marqués (sur un serveur, ce que donne sa liste). **Appliquer à tous** fait de même pour le reste de la tâche ; les dossiers qui ne peuvent pas être fusionnés sont toujours redemandés. Un Remplacer choisi là où il y a une corbeille est aussi redemandé quand la tâche arrive à un endroit sans corbeille ; il en va de même pour *Remplacer seulement les plus anciens* ci-dessous. Le menu **Pour tous** fixe à la place une règle pour chaque conflit : *Toujours demander*, *Remplacer seulement les plus anciens* ou *Ignorer les identiques* (même taille et même date). La règle en vigueur est affichée la fois suivante, et *Toujours demander* la lève. Sur un serveur ou un partage sans corbeille, Remplacer supprime définitivement l’élément existant, sans retour possible ; la fenêtre le dit, et Retour signifie alors Conserver les deux. Échap annule toujours.

Quand un fichier d’un dossier ne peut pas être copié, la copie de ce dossier s’arrête et Bamboo supprime ce qu’il a écrit, pour ne laisser aucun dossier à moitié copié. Un déplacement ne supprime jamais l’original avant que toute la copie soit arrivée.

Un dossier venant d’un serveur fait exception : un élément que le serveur refuse (un lien qui ne mène nulle part, un fichier que vous ne pouvez pas lire) est laissé de côté et nommé à la fin, et le reste est copié. Lors d’un déplacement, cet élément reste sur le serveur.

Maintenez un élément glissé environ une seconde au-dessus d’un dossier : le dossier s’ouvre et vous pouvez déposer l’élément plus profondément, comme dans le Finder.

## Sélectionner

Cliquez sur un élément pour le sélectionner. Un ⇧-clic sélectionne tout jusqu’à cet élément, un ⌘-clic ajoute ou retire un élément, ⌘A sélectionne tout. Vous pouvez aussi tracer un rectangle en faisant glisser : dans la présentation Icônes, partez d’un espace vide ; dans la présentation Détails, partez de n’importe quel endroit d’une ligne, sauf de l’icône ou du nom. Un glissement qui part de l’icône ou du nom déplace les fichiers.

## Nouveau, renommer, dupliquer

- Nouveau dossier : ⇧⌘N. Nouveau fichier texte : Fichier > Nouveau fichier texte.
- Renommer : F2, ou clic droit > Renommer. Si le nouveau nom supprimait ou changeait l’extension (stary.zip en zprava), Bamboo demande comme le Finder : conserver l’extension (Retour), utiliser le nouveau nom ou Annuler (Échap). Il ne demande rien pour les dossiers ni si seule la casse de l’extension change.
- Dupliquer : ⌘D.
- Nouveau dossier avec la sélection : ⌃⌘N crée un dossier à côté des éléments sélectionnés et les y déplace.
- Copier le chemin : ⌥⌘C copie le chemin complet des éléments sélectionnés, ou du dossier où vous êtes.

## Renommer plusieurs fichiers à la fois

Sélectionnez plusieurs éléments et appuyez sur F2 (Fichier > Renommer 3 éléments…). ⇧F2 ouvre aussi la même feuille pour un seul élément. Une feuille s’ouvre, avec les étapes en haut et, en dessous, un tableau de tous les anciens et nouveaux noms. La partie du nom qui change est en couleur.

Ajoutez autant d’étapes que nécessaire. Elles s’appliquent de haut en bas et vous pouvez les monter et les descendre :

- **Rechercher et remplacer** : en respectant la casse ou non. Quand Expression régulière est activé, `$1` dans le remplacement désigne le premier groupe entre parenthèses.
- **Numéro** : où commencer, combien ajouter à chaque fois, combien de chiffres, et si le numéro se place avant le nom, après le nom ou à sa place. Les numéros suivent l’ordre de tri du dossier.
- **Date** : le jour où une photo a été prise, ou la date de modification ou de création du fichier, dans l’un des quatre formats.
- **Casse** : majuscules ou minuscules.
- **Ajouter du texte** au début ou à la fin.

Sous les étapes, **Règles** garde des étapes sous un nom : *Enregistrer les étapes sous…* enregistre les étapes actuelles, une règle enregistrée dans la liste remet ses étapes, et *Renommer la règle* et *Supprimer la règle* modifient la liste. Enregistrer sous un nom déjà pris demande avant de remplacer les étapes, et Supprimer la règle demande aussi. Les règles ne sont conservées que sur ce Mac.

L’extension n’est pas touchée, sauf si vous activez Modifier aussi les extensions. Un nom inutilisable est en rouge, avec la raison à côté : un nom vide, un nom que deux éléments partageraient, un nom déjà présent dans le dossier. Renommer reste désactivé tant que tous les noms ne sont pas corrects.

L’ensemble du changement de nom compte pour une étape dans Édition > Annuler. Il fonctionne dans les dossiers de ce Mac et sur les disques montés, pas sur les serveurs SFTP, FTP et S3 ni sur les téléphones, et pas dans Récents, les tags ou les résultats de recherche.

## Faire pivoter des images

Clic droit sur une ou plusieurs images > Faire pivoter à gauche ou Faire pivoter à droite les tourne sans ouvrir la visionneuse. Comme dans la visionneuse, seule l’orientation enregistrée dans le fichier change et l’image n’est pas recompressée. Les commandes sont proposées pour les fichiers JPEG, HEIC, PNG, TIFF et Photoshop. Un seul ⌘Z annule toutes les images tournées ensemble. Si une image ne peut pas être tournée, un message la nomme.

## Convertir des images

Clic droit sur une ou plusieurs images > Convertir l’image… ouvre une fenêtre avec le format (JPEG, HEIC ou PNG), la qualité, la taille (originale, 640, 1280, 2560 pixels ou le plus grand côté de votre choix) et Supprimer les métadonnées (EXIF, GPS), désactivé par défaut. Chaque résultat est un nouveau fichier à côté de l’original, nommé par exemple « photo 2.jpg » ; l’original n’est jamais modifié. Les images animées et à plusieurs pages (GIF, APNG, pages TIFF) et les photos RAW sont ignorées, et la file d’attente le signale. Les images sont lues et écrites par le décodeur isolé, pas par l’app elle-même.

## La corbeille

⌘⌫ place la sélection dans la corbeille, d’où elle peut être remise en place. Sur un partage réseau sans corbeille, Bamboo demande d’abord, car les fichiers seraient supprimés définitivement. Là où une suppression est irréversible, la question a Annuler pour choix par défaut : Retour et Échap annulent tous les deux.

La corbeille de la barre latérale l’ouvre. macOS ne permet qu’aux apps disposant de l’accès complet au disque de voir le contenu de la corbeille. Bamboo affiche donc un bouton qui ouvre la bonne page de Réglages Système. Activez-y Bamboo Files et rouvrez la corbeille. Vider la corbeille demande confirmation avant de supprimer quoi que ce soit. La commande vide aussi la corbeille des autres disques connectés, et la question le précise. Un disque qui met plus de deux secondes à répondre, par exemple parce qu’il doit démarrer, est laissé de côté ; videz à nouveau la corbeille une fois qu’il est prêt.

Les fichiers sur les serveurs SFTP, FTP et S3 n’ont pas de corbeille : leur suppression est définitive, et Bamboo le signale avant de supprimer.

## Tags

Bamboo utilise les tags du Finder, enregistrés avec les fichiers. Les fichiers avec des tags affichent des points de couleur à côté du nom. Clic droit > Tags ajoute ou retire un tag. Les tags de la barre latérale listent tous les fichiers qui portent ce tag. Réglages > Tags renomme les tags et change leurs couleurs.

## Lire les informations

⌘I (et Lire les informations dans le menu Fichier et le menu contextuel) affiche [l’inspecteur](inspector.md) à côté des fichiers, sur le fichier ou le dossier sélectionné. Un second appui masque l’inspecteur. Il donne la taille, les dates, l’emplacement, la provenance et les autorisations : lecture, écriture et exécution, la même chose en nombre, le propriétaire, le groupe et le verrou. Sans sélection, il montre le dossier courant. Sur les serveurs SFTP et FTP, l’inspecteur modifie aussi les autorisations, si le serveur le permet. Tant qu’il est visible, l’entrée s’appelle « Masquer les infos ».

## Annuler

Édition > Annuler (⌘Z) annule le dernier placement dans la corbeille, changement de nom, déplacement, copie, duplication, nouveau dossier ou nouveau fichier texte, comme dans le Finder. Il en va de même pour le changement de nom de plusieurs fichiers, la modification des autorisations et la rotation d’une image dans la visionneuse. Édition > Rétablir (⇧⌘Z) le refait. Annuler une copie place les copies dans la corbeille. Les opérations sur les serveurs SFTP, FTP et S3 ne peuvent pas être annulées, car un serveur n’a pas de corbeille.

## Ouvrir des fichiers

Retour ou un double-clic ouvre un fichier dans son app par défaut. Clic droit > Ouvrir avec choisit une autre app. Les images s’ouvrent dans la visionneuse de Bamboo Files ; voir [Images](pictures.md). Un fichier sur un serveur est d’abord téléchargé ; voir [Serveurs et dossiers réseau](servers.md) pour savoir comment les modifications retournent sur le serveur.

## Carte de l’espace

Faites un clic droit sur un dossier, un disque ou un favori et choisissez **Afficher la carte de l’espace** (ou la même commande du menu Fichier) pour voir ce qui occupe la place. Chaque élément du dossier est une carte : plus la carte est grande, plus l’élément occupe de place sur le disque, le plus grand en haut à gauche. La carte d’un dossier a un en-tête avec son nom et sa taille et montre ce qu’il contient ; ouvrez-la pour aller plus loin. Les sept premiers éléments ont chacun une couleur, la même que dans la liste à côté de la carte ; le reste est gris. La carte se remplit pendant que Bamboo compte ; le bouton Arrêter de l’en-tête de la fenêtre interrompt le comptage et garde ce qui a été trouvé, **Analyser à nouveau** recommence.

Survolez une pièce pour voir dans une bulle son nom, son emplacement, sa taille et sa part ; sa ligne dans la liste s’illumine aussi, et inversement. Cliquez sur un dossier pour l’ouvrir et sur un fichier pour voir son chemin et sa taille sous la carte, de la même façon sur la carte et dans la liste. Le bouton Remonter, Échap ou une étape du chemin au-dessus de la carte reviennent en arrière. Une carte **Éléments plus petits** représente de nombreux éléments trop petits pour être dessinés. Faites un clic droit sur n’importe quoi, y compris l’en-tête d’une carte, pour **Afficher dans le dossier parent**, **Afficher dans le Finder** et **Placer dans la corbeille**. La mise à la corbeille peut être annulée avec Édition > Annuler, et la carte recalcule les tailles sans nouvelle analyse.

À côté de la carte se trouve la liste des plus gros éléments du dossier affiché, avec leur taille et leur part. Elle montre les mêmes éléments que la carte et est conçue pour VoiceOver : chaque ligne dit le nom, le genre, la taille et la part, et l’action Ouvrir entre dans un dossier.

Le total peut différer de celui du Finder. Bamboo additionne ce que les fichiers occupent sur le disque. Sur un disque APFS, les clones (copies qui partagent leurs données) et les instantanés peuvent être comptés deux fois, et un fichier à plusieurs noms est compté une fois. Prenez les chiffres comme un bon repère de l’endroit où la place est passée, pas comme un bilan exact.

Certains dossiers ne peuvent pas être lus sans **Accès complet au disque**. Sans lui, la carte dit combien sont restés fermés et propose un bouton qui ouvre Réglages Système ; activez-y Bamboo Files et analysez à nouveau. Bamboo Files ne peut pas l’activer lui-même. S’il est déjà activé, quelques dossiers système restent fermés quand même, car macOS les protège de toutes les apps. La carte le dit et ne redemande pas l’accès ; c’est normal, et l’avis peut être fermé.
