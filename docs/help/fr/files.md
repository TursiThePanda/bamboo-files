# Travailler avec les fichiers

## Copier, déplacer et coller

Copiez avec ⌘C et collez avec ⌘V. Pour déplacer au lieu de copier, utilisez ⌥⌘V (Déplacer ici) là où vous colleriez, ou coupez d’abord avec ⌘X. Le glisser-déposer fonctionne dans Bamboo Files et depuis ou vers d’autres apps. Avec deux sous-fenêtres, F5 copie la sélection dans l’autre sous-fenêtre et F6 l’y déplace.

Les copies et les déplacements passent par une file d’attente en bas de la fenêtre. Elle affiche la progression et la vitesse, et propose des boutons pour suspendre et arrêter. Une seule tâche s’exécute à la fois, pour que deux copies ne se disputent pas un disque. Une copie sur le même disque APFS crée un clone, instantané et sans espace supplémentaire.

Quand un fichier du même nom existe déjà, Bamboo demande : Remplacer, Ignorer ou Conserver les deux, avec une case pour faire de même pour les suivants.

## Nouveau, renommer, dupliquer

- Nouveau dossier : ⇧⌘N. Nouveau fichier texte : Fichier > Nouveau fichier texte.
- Renommer : F2, ou clic droit > Renommer.
- Dupliquer : ⇧⌘D.
- Copier le chemin : ⌥⌘C copie le chemin complet des éléments sélectionnés, ou du dossier où vous êtes.

## La corbeille

⌘⌫ place la sélection dans la corbeille, d’où elle peut être remise en place. Sur un partage réseau sans corbeille, Bamboo demande d’abord, car les fichiers seraient supprimés définitivement.

La corbeille de la barre latérale l’ouvre. macOS ne permet qu’aux apps disposant de l’accès complet au disque de voir le contenu de la corbeille. Bamboo affiche donc un bouton qui ouvre la bonne page de Réglages Système. Activez-y Bamboo Files et rouvrez la corbeille. Vider la corbeille demande confirmation avant de supprimer quoi que ce soit.

Les fichiers sur les serveurs SFTP, FTP et S3 n’ont pas de corbeille : leur suppression est définitive, et Bamboo le signale avant de supprimer.

## Tags

Bamboo utilise les tags du Finder, enregistrés avec les fichiers. Les fichiers avec des tags affichent des points de couleur à côté du nom. Clic droit > Tags ajoute ou retire un tag. Les tags de la barre latérale listent tous les fichiers qui portent ce tag. Réglages > Tags renomme les tags et change leurs couleurs.

## Lire les informations

⌘I ouvre les informations de la sélection : taille, dates, emplacement et autorisations : lecture, écriture et exécution, la même chose en nombre, le propriétaire, le groupe et le verrou. Sur les serveurs SFTP et FTP, la fenêtre d’informations modifie aussi les autorisations, si le serveur le permet.

## Annuler

Édition > Annuler (⌘Z) annule le dernier placement dans la corbeille, changement de nom, déplacement, copie, duplication, nouveau dossier ou nouveau fichier texte, comme dans le Finder. Édition > Rétablir (⇧⌘Z) le refait. Annuler une copie place les copies dans la corbeille. Les opérations sur les serveurs SFTP, FTP et S3 ne peuvent pas être annulées, car un serveur n’a pas de corbeille.

## Ouvrir des fichiers

Retour ou un double-clic ouvre un fichier dans son app par défaut. Clic droit > Ouvrir avec choisit une autre app. Un fichier sur un serveur est d’abord téléchargé ; voir [Serveurs et dossiers réseau](servers.md) pour savoir comment les modifications retournent sur le serveur.
