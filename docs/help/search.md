# Search

⌘F, or the magnifier at the end of the path, turns the path bar into a search field. Type part of a name. Bamboo searches the folder you are in and every folder below it, ignoring case and accents, and updates the results as you type.

On your Mac's disks the search uses Spotlight's index and is instant. In folders Spotlight has not indexed (network shares, hidden folders, disks taken out of its index), Bamboo walks the folders itself, which takes longer.

Esc or the ✕ in the field goes back to the folder. Back also returns to the folder you searched in.

## On servers (SFTP, FTP, S3)

On an SFTP, FTP or S3 server nothing is indexed, so Bamboo asks the server. Typing in the search field only filters the folder you are in, as you type. Press Return, or click Search Subfolders, to search the folders below it too; the finds appear as they come, with the folder they are in, and a bar under the list shows the progress and Cancel (Esc does the same).

So that a search cannot run for ever or flood the server, it stops at these limits: folders 12 levels deep, 5,000 folders, 2,000 finds and 3 minutes. On S3 there are no folders to walk: Bamboo reads the list of files page by page (1,000 files each) and stops after 200 pages. When a search stops at a limit, or a folder could not be read, the line under the list says Incomplete and why, and Continue goes on from where it stopped. Folders that could not be read are skipped and counted.

An FTP server is searched over a second connection, so the folder you are browsing stays usable. If the server does not allow a second connection, Bamboo asks whether the search may use the one the panel uses; the panel and its transfers then wait until the search ends.

On S3 every 1,000 files listed is one request, and with paid storage requests cost a little. Searching a whole bucket is therefore asked about first, and it is cheaper to open a folder in the bucket first and search there.

Phones (MTP) have no search.

## Saved searches

The + next to the magnifier in the search field (Save Search) keeps the search in the sidebar. Bamboo asks for a name and offers the text and the folder to start with. The search appears in the Searches section of the sidebar, and a click runs it again in the same folder. Only the text and the folder are saved, so the results are always counted again. A search on a server keeps the address of the folder (protocol, user, host, port and path), never a password or a key. A click connects to the server first, opens the folder and starts the search at once; if the connection fails, the error is shown as when you open the folder, and no search starts. The same text in the same folder on two servers is two searches.

Right-click a saved search for Open in New Tab, Rename and Remove from Searches; drag to reorder. When the folder is not available, for example a disk that is unplugged, the search is dimmed. The section shows once you have saved a search, and Settings > Sidebar can hide it.
