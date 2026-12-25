# Archives

## Extraire

Clic droit sur une archive > Extraire ici, ou Extraire dans l’autre sous-fenêtre avec deux sous-fenêtres. Si « Double-cliquer sur une archive l’extrait » est activé dans Réglages > Archives, un double-clic fait de même.

Bamboo extrait les archives ZIP, tar (gz, bz2, xz), 7z, RAR, xar et cpio, y compris chiffrées et découpées. Un fichier compressé seul (`log.txt.gz`, aussi bz2 et xz) redonne ce fichier. Pour une archive découpée, ouvrez la première partie (`name.7z.001`) ; Bamboo lit l’ensemble. Une archive contenant un seul élément s’extrait sous la forme de cet élément ; plusieurs éléments vont dans un dossier portant le nom de l’archive.

Pour une archive chiffrée, Bamboo demande le mot de passe, et le redemande s’il était incorrect.

## Compresser

Clic droit > Compresser en ZIP crée une archive au format choisi dans Réglages > Archives. Le nom de la commande l’indique. Compresser avec des options… ouvre une fenêtre avec le format, un mot de passe (saisi deux fois) et le découpage en parties. Les éléments de même nom venant de dossiers différents y sont tous placés ; le deuxième est numéroté, par exemple report 2.pdf.

- ZIP conserve les informations propres à macOS, comme les tags, et s’ouvre partout.
- 7z et tar.xz donnent les fichiers les plus petits.
- Un mot de passe chiffre ZIP et 7z en AES-256. Pour 7z, Réglages > Archives détermine si les noms de fichiers sont aussi masqués.
- Les liens sont enregistrés comme liens dans tous les formats, et non comme les fichiers vers lesquels ils pointent.
- Le découpage (7z et ZIP) coupe l’archive en parties d’une taille donnée ou en un nombre de parties.

Bamboo ne peut pas créer d’archives RAR. Il faut pour cela l’outil payant de RARLAB.

## Mots de passe

Si « Enregistrer les mots de passe des archives dans le trousseau » est activé, un mot de passe qui a fonctionné est enregistré et essayé en premier la fois suivante. Oublier les mots de passe enregistrés les supprime tous.

7z, RAR et les archives chiffrées sont traités par 7-Zip, inclus dans l’app.
