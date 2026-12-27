# Rechercher

⌘F, ou la loupe au bout du chemin, transforme la barre du chemin en champ de recherche. Tapez une partie d’un nom. Bamboo cherche dans le dossier où vous êtes et dans tous les dossiers qu’il contient, sans tenir compte des majuscules ni des accents, et met à jour les résultats pendant la saisie.

Sur les disques de votre Mac, la recherche utilise l’index de Spotlight et est instantanée. Les dossiers que Spotlight n’a pas indexés (partages réseau, dossiers masqués, disques exclus de l’index) sont parcourus par Bamboo lui-même, ce qui prend plus de temps.

Échap ou le ✕ du champ ramène au dossier. Précédent ramène aussi au dossier où vous avez cherché.

## Sur les serveurs (SFTP, FTP, S3)

Sur un serveur SFTP, FTP ou S3, rien n’est indexé : Bamboo interroge donc le serveur. Taper dans le champ de recherche ne fait que filtrer le dossier où vous êtes, au fil de la frappe. Entrée, ou le bouton Chercher aussi dans les sous-dossiers, cherche aussi dans les dossiers en dessous ; les résultats apparaissent au fur et à mesure, avec le dossier où ils se trouvent, et une barre sous la liste montre la progression et Annuler (Échap fait de même).

Pour qu’une recherche ne dure pas indéfiniment et ne submerge pas le serveur, elle s’arrête à ces limites : dossiers jusqu’à 12 niveaux de profondeur, 5 000 dossiers, 2 000 résultats et 3 minutes. Sur S3, il n’y a pas de dossiers à parcourir : Bamboo lit la liste des fichiers page par page (1 000 fichiers chacune) et s’arrête après 200 pages. Quand une recherche s’arrête à une limite ou qu’un dossier n’a pas pu être lu, la ligne sous la liste indique Incomplète et pourquoi, et Continuer reprend là où elle s’était arrêtée. Les dossiers illisibles sont ignorés et comptés.

Un serveur FTP est parcouru par une seconde connexion, afin que le dossier que vous parcourez reste utilisable. Si le serveur n’en autorise pas une seconde, Bamboo demande si la recherche peut utiliser celle du panneau ; le panneau et ses transferts attendent alors la fin de la recherche.

Sur S3, chaque tranche de 1 000 fichiers listés est une requête, et avec un stockage payant les requêtes coûtent un peu. La recherche dans tout un bucket est donc demandée d’abord ; il est moins coûteux d’ouvrir d’abord un dossier du bucket et de chercher dedans.

Les téléphones (MTP) n’ont pas de recherche.

## Recherches enregistrées

Le + à côté de la loupe dans le champ de recherche (Enregistrer la recherche) garde la recherche dans la barre latérale. Bamboo demande un nom et propose le texte et le dossier pour commencer. La recherche apparaît dans la section Recherches de la barre latérale, et un clic la relance dans le même dossier. Seuls le texte et le dossier sont enregistrés : les résultats sont donc toujours recomptés. Une recherche sur un serveur garde l’adresse du dossier (protocole, utilisateur, hôte, port et chemin), jamais un mot de passe ni une clé. Un clic se connecte d’abord au serveur, ouvre le dossier et lance aussitôt la recherche ; si la connexion échoue, l’erreur s’affiche comme à l’ouverture normale du dossier et aucune recherche ne démarre. Le même texte dans le même dossier sur deux serveurs fait deux recherches.

Un clic droit sur une recherche enregistrée donne Ouvrir dans un nouvel onglet, Renommer et Retirer des recherches ; faites glisser pour réorganiser. Quand le dossier n’est pas disponible, par exemple un disque débranché, la recherche est estompée. La section apparaît dès que vous avez enregistré une recherche, et Réglages > Barre latérale peut la masquer.
