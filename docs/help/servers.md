# Servers and network folders

## Connecting

File > Connect to Server… (⌘K), or Connect to Server… in the Servers section of the sidebar, opens the connect dialog. Choose the protocol, fill in the server and the rest, and click Connect. With "Save to Servers in the sidebar" ticked, the server stays in the sidebar and a click connects it again. A new server is saved once it has connected. A whole address, such as smb://nas/photos, can be pasted into Server; Bamboo Files puts its parts into the right fields. The name, icon and group are under More Options. Right-click a saved server to edit it, rename it in the sidebar or remove it.

Passwords are kept in your login Keychain, never in a file.

If you change a saved server's host or protocol, Bamboo does not send the old password to the new place: it forgets it and asks for a new one the next time you connect (or you type one in the edit dialog).

You can also type an address in the path bar (⌘L): `smb://nas.local/share`, `nfs://server/export`, `https://dav.example.com/files`, `sftp://user@host/folder`, `ftp://host/folder`, `s3://ACCESSKEY@endpoint/bucket`. For a server that is not saved yet, the connect dialog opens filled in.

Servers on your local network that announce themselves (SMB, NFS, WebDAV, SFTP) appear on their own under On This Network, below Servers. A click on one connects; macOS asks for the login and the share where it needs to. Shares that Finder or another app has connected are listed under Servers until they are disconnected; right-click one and choose Add to Servers… to keep it.

## Icon, colour and groups

In the connect dialog, **Icon** picks a symbol and a colour for the server; “Default by protocol” keeps the protocol's own symbol. Once you have a group, **Group** puts the server in it. The same choices are in Settings > Servers, where you also make, rename, fold and delete groups, and in the sidebar: right-click a server > Move to Group, right-click a group > Rename or Delete Group….

## SMB, NFS and WebDAV

These are mounted the way Finder's Connect to Server does it: the share appears under /Volumes and every app can use it.

"Connect when Bamboo starts and reconnect after sleep or a network change" keeps the share mounted while Bamboo Files is open. After the Mac wakes up or changes network, Bamboo waits for the network and mounts the share again. The sidebar shows whether a server is connected, connecting or unreachable. When the server refuses the name or password, Bamboo does not try again by itself, because many servers lock an account after several wrong logins. Connect by hand or edit the server, and it goes on.

WebDAV goes over HTTPS. For a home NAS or a test server on the local network that cannot do HTTPS, turn on "Plain HTTP, without TLS (test servers on the LAN only)" in the connect dialog, or type an address that starts with `http://` or `webdav://` in the path bar (`https://` and `davs://` keep it off). Over plain HTTP the files travel unencrypted, and so does the password if the server signs in with Basic: use it only on a network you trust. The switch is off by default and is not carried over when you change the protocol. If the server needs no login, leave the user name empty: Bamboo then connects as a guest. A server that does need a login says so, and you enter the user name and password.

## SFTP

Bamboo uses the Mac's own ssh, so it works like `ssh` in Terminal: your keys in ~/.ssh, the ssh agent, aliases from ~/.ssh/config (Host, User, Port, ProxyJump) and known_hosts. The server can be an alias from ~/.ssh/config. An empty folder opens your home folder on the server.

When ssh needs a password or a key passphrase, Bamboo shows its own dialog. A question that comes from the server itself (for example a one-time code) is titled with the server's name, so you know the answer goes there. The first time you connect to a server, Bamboo shows its key fingerprint and asks whether to trust it, as ssh does.

## FTP and FTPS

Choose the encryption in the connect dialog: none, explicit TLS (port 21) or implicit TLS (port 990). Without TLS, FTP sends the password and the files unencrypted. Leave the user name empty for anonymous FTP.

"Accept a self-signed certificate" is for your own device on the local network, such as a NAS or a router with its own certificate. Without it, a certificate the Mac does not trust is refused.

At the first connection Bamboo Files shows the certificate's SHA-256 fingerprint. Compare it with the one your device shows, then click Connect. Bamboo Files remembers that certificate and refuses to connect if the server ever presents another one. If the device really got a new certificate, edit the server and turn the option off and on again.

## S3

Amazon S3 and compatible servers: MinIO, RustFS, Garage, Ceph, Backblaze B2, Wasabi and others. Enter the endpoint as the server (`s3.amazonaws.com` for Amazon), the access key and the secret key, and the region if your provider needs one. Leave the bucket empty to see all buckets.

At the top level, New Folder makes a bucket. Bamboo asks for its name first, because S3 cannot rename a bucket. Large files go up in parts. The storage class for new files is set for each server, under More Options in the connect dialog.

## Working with server files

SFTP, FTP and S3 are browsed by Bamboo itself, so other apps do not see them as disks. Inside Bamboo they work like any folder: copy, paste and drag files in and out, rename, make folders, delete. Transfers go through the same queue as local copies, with progress, pause and stop.

Deleting on a server is permanent; Bamboo asks first.

Opening a file downloads it to a local copy first. When you save it in the app you edited it in, Bamboo sends it back to the server. If someone changed the file on the server in the meantime, Bamboo asks whether to upload your version. Settings > Servers turns this off. If the changes do not reach the server before you quit, your version stays on this Mac and Bamboo offers to upload it at the next start. Bamboo keeps up to about 1 GB of these copies and removes the ones used longest ago, never one with changes that are not on the server.

Files downloaded from a server get the same quarantine mark as downloads in Safari, so macOS checks an app or a script before it runs.
