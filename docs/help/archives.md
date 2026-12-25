# Archives

## Extracting

Right-click an archive > Extract Here, or Extract to Other Pane with two panes. With "Double-click on an archive extracts it" on in Settings > Archives, a double-click does the same.

Bamboo extracts ZIP, tar (gz, bz2, xz), 7z, RAR, xar and cpio, including encrypted and split archives. A single file compressed on its own (`log.txt.gz`, also bz2 and xz) unpacks to that file. For a split archive, open the first part (`name.7z.001`); Bamboo reads the whole set. An archive with one item inside extracts as that item; several items go into a folder named after the archive.

For an encrypted archive Bamboo asks for the password, and asks again if it was wrong.

## Compressing

Right-click > Compress to ZIP makes an archive in the format chosen in Settings > Archives. The name of the command says which one. Compress with Options… opens a dialog with the format, a password (typed twice) and splitting into parts. Items of the same name from different folders all go in; the second one is numbered, for example report 2.pdf.

- ZIP keeps macOS details such as tags and opens everywhere.
- 7z and tar.xz make the smallest files.
- A password encrypts ZIP and 7z with AES-256. For 7z, Settings > Archives decides whether the file names are hidden too.
- Links are stored as links in every format, not as the files they point to.
- Splitting (7z and ZIP) cuts the archive into parts of a given size or into a number of parts.

Bamboo cannot make RAR archives. That needs RARLAB's paid tool.

## Passwords

With "Remember archive passwords in the Keychain" on, a password that worked is saved and tried first next time. Forget Saved Passwords removes them all.

7z, RAR and encrypted archives are handled by 7-Zip, which comes inside the app.
