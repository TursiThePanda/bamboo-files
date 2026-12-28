# Servidores y carpetas de red

## Conectarse

Archivo > Conectarse al servidor… (⌘K), o Conectarse al servidor… en la sección Servidores de la barra lateral, abre el cuadro de diálogo de conexión. Elige el protocolo, rellena el servidor y lo demás, y haz clic en Conectar. Con "Guardar en Servidores en la barra lateral" marcado, el servidor se queda en la barra lateral y un clic lo vuelve a conectar. Un servidor nuevo se guarda cuando se ha conectado. En Servidor se puede pegar una dirección completa, como smb://nas/photos, y Bamboo Files reparte sus partes en los campos correctos. El nombre, el icono y el grupo están en Más opciones. Haz clic con el botón derecho en un servidor guardado para editarlo, renombrarlo en la barra lateral o eliminarlo.

Las contraseñas se guardan en tu llavero de inicio de sesión, nunca en un archivo.

Si cambias el host o el protocolo de un servidor guardado, Bamboo no envía la contraseña antigua al nuevo destino: la olvida y te pide una nueva la próxima vez que te conectes (o la escribes en el diálogo de edición).

También puedes escribir una dirección en la barra de ruta (⌘L): `smb://nas.local/share`, `nfs://server/export`, `https://dav.example.com/files`, `sftp://user@host/folder`, `ftp://host/folder`, `s3://ACCESSKEY@endpoint/bucket`. Si el servidor todavía no está guardado, se abre el cuadro de diálogo de conexión ya rellenado.

Los servidores de tu red local que se anuncian (SMB, NFS, WebDAV, SFTP) aparecen solos en la sección En esta red, debajo de Servidores. Un clic en uno lo conecta; macOS pide el inicio de sesión y el recurso compartido cuando hace falta. Los recursos compartidos que ha conectado el Finder u otra app están en Servidores hasta que se desconectan; para conservarlos, haz clic con el botón derecho y elige Añadir a Servidores….

## Icono, color y grupos

En el cuadro de conexión, **Icono** elige un símbolo y un color para el servidor; «Predeterminado según el protocolo» conserva el símbolo del protocolo. Cuando hay algún grupo, **Grupo** coloca el servidor en él. Las mismas opciones están en Ajustes > Servidores, donde también creas, renombras, contraes y eliminas grupos, y en la barra lateral: clic derecho en un servidor > Mover al grupo; clic derecho en un grupo > Renombrar o Eliminar grupo….

## SMB, NFS y WebDAV

Se montan igual que con Conectarse al servidor del Finder: el recurso compartido aparece en /Volumes y todas las apps pueden usarlo.

"Conectar al iniciar Bamboo y volver a conectar tras el reposo o un cambio de red" mantiene montado el recurso compartido mientras Bamboo Files está abierto. Cuando el Mac sale del reposo o cambia de red, Bamboo espera a la red y vuelve a montar el recurso compartido. La barra lateral muestra si un servidor está conectado, conectándose o inaccesible. Si el servidor rechaza el nombre o la contraseña, Bamboo no vuelve a intentarlo por sí solo, porque muchos servidores bloquean una cuenta tras varios inicios de sesión fallidos. Conecta a mano o edita el servidor y todo sigue.

WebDAV usa HTTPS. Para un NAS doméstico o un servidor de prueba en la red local que no admite HTTPS, active «HTTP sin TLS (solo servidores de prueba en la red local)» en el diálogo de conexión, o escriba en la barra de ruta una dirección que empiece por `http://` o `webdav://` (`https://` y `davs://` lo dejan desactivado). Con HTTP simple los archivos viajan sin cifrar, y con el inicio de sesión Basic también la contraseña: úselo solo en una red de confianza. El interruptor está desactivado por defecto y no se mantiene al cambiar de protocolo. Si el servidor no necesita inicio de sesión, deje vacío el nombre de usuario: Bamboo se conecta como invitado. Un servidor que sí lo necesita lo indica y usted introduce el usuario y la contraseña.

## SFTP

Bamboo usa el ssh del propio Mac, así que funciona como `ssh` en Terminal: tus claves de ~/.ssh, el agente de ssh, los alias de ~/.ssh/config (Host, User, Port, ProxyJump) y known_hosts. El servidor puede ser un alias de ~/.ssh/config. Una carpeta vacía abre tu carpeta de inicio en el servidor.

Cuando ssh necesita una contraseña o la frase de contraseña de una clave, Bamboo muestra su propio cuadro de diálogo. Una pregunta que procede del propio servidor (por ejemplo, un código de un solo uso) lleva como título el nombre del servidor, para que sepas que la respuesta va allí. La primera vez que te conectas a un servidor, Bamboo muestra la huella de su clave y pregunta si confiar en él, como hace ssh.

## FTP y FTPS

Elige el cifrado en el cuadro de diálogo de conexión: ninguno, TLS explícito (puerto 21) o TLS implícito (puerto 990). Sin TLS, FTP envía la contraseña y los archivos sin cifrar. Deja el nombre de usuario vacío para FTP anónimo.

"Aceptar un certificado autofirmado" es para tu propio dispositivo en la red local, como un NAS o un router con su propio certificado. Sin esta opción, se rechaza un certificado en el que el Mac no confía.

En la primera conexión, Bamboo Files muestra la huella SHA-256 del certificado. Compárala con la que muestra tu dispositivo y haz clic en Conectar. Bamboo Files recuerda ese certificado y rechaza la conexión si el servidor presenta otro. Si el dispositivo de verdad tiene un certificado nuevo, edita el servidor y desactiva y vuelve a activar la opción.

## S3

Amazon S3 y servidores compatibles: MinIO, RustFS, Garage, Ceph, Backblaze B2, Wasabi y otros. Introduce el endpoint como servidor (`s3.amazonaws.com` para Amazon), la clave de acceso y la clave secreta, y la región si tu proveedor la necesita. Deja el bucket vacío para ver todos los buckets.

En el nivel superior, Carpeta nueva crea un bucket. Bamboo pregunta primero su nombre, porque S3 no puede cambiar el nombre de un bucket. Los archivos grandes se suben por partes. La clase de almacenamiento de los archivos nuevos se elige para cada servidor en Más opciones, en el cuadro de diálogo de conexión.

## Trabajar con archivos del servidor

SFTP, FTP y S3 los explora el propio Bamboo, así que otras apps no los ven como discos. Dentro de Bamboo funcionan como cualquier carpeta: copiar, pegar y arrastrar archivos hacia dentro y hacia fuera, renombrar, crear carpetas, eliminar. Las transferencias pasan por la misma cola que las copias locales, con progreso, pausa y detención.

Eliminar en un servidor es permanente; Bamboo pregunta antes.

Al abrir un archivo, primero se descarga a una copia local. Cuando lo guardas en la app en la que lo has editado, Bamboo lo devuelve al servidor. Si alguien ha modificado el archivo en el servidor mientras tanto, Bamboo pregunta si quieres subir tu versión. Ajustes > Servidores desactiva esto. Si los cambios no llegan al servidor antes de que salgas, tu versión se queda en este Mac y Bamboo ofrece subirla la próxima vez que se abra. Bamboo guarda hasta 1 GB aproximadamente de estas copias y elimina las que llevan más tiempo sin usarse, nunca una con cambios que no estén en el servidor.

Los archivos descargados de un servidor reciben la misma marca de cuarentena que las descargas de Safari, así que macOS comprueba una app o un script antes de que se ejecute.
