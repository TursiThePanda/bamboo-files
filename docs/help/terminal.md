# Open in Terminal

File > Open in Terminal (⇧⌘T), or a right-click on a folder, opens a new terminal window in that folder. With nothing selected it opens the folder you are in.

On an SFTP server it opens an ssh session to that server, already in that folder. It uses the Mac's ssh, so your keys and ~/.ssh/config work, and a password is asked in the terminal. FTP and S3 have no shell, so the command is not offered there.

Settings > General > "Open in Terminal uses" picks the app. The Mac's Terminal is the default. The menu lists the terminals you have installed that can open a folder, such as Ghostty, iTerm, Warp, WezTerm, kitty, Alacritty, Hyper and Rio.
