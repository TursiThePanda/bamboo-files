# Teléfonos Android

Bamboo Files abre como un disco un teléfono Android conectado por USB. Incluye la parte de teléfonos de [Droidmount](<https://github.com/TursiThePanda/droidmount>), así que no hace falta instalar nada más aparte de macFUSE.

## Configuración

Un Mac no puede leer por sí solo los archivos de un teléfono Android: Android los comparte mediante MTP, que macOS no entiende. Bamboo Files convierte el teléfono en un disco con la ayuda de macFUSE, un complemento gratuito que permite a las apps mostrar otros tipos de discos. Muchas apps lo usan para unidades en la nube y de red.

La primera vez que conectas un teléfono, Bamboo Files ofrece la configuración. También puedes abrirla en Ajustes > General > Teléfonos Android > Configurar…

1. Haz clic en Instalar macFUSE. Bamboo Files descarga el instalador oficial, comprueba que su desarrollador lo ha firmado y que Apple lo ha revisado, y lo abre. El instalador te pide la contraseña una vez.
2. Haz clic en Abrir Ajustes del Sistema. Cambia la lista a "Por categoría", haz clic en ⓘ junto a "Extensiones del sistema de archivos" y activa macFUSE y macFUSE (local).

Cuando los dos pasos muestran una marca de verificación, conecta el teléfono. Si haces clic en Ahora no, Bamboo Files no vuelve a ofrecer la configuración por sí solo y funciona como antes, solo que sin teléfonos.

macFUSE se puede eliminar en cualquier momento con su propio desinstalador, en /Library/Filesystems/macfuse.fs/Contents/Resources.

## Ajustes

En Ajustes > General > Teléfonos Android:

- **Abrir los teléfonos Android conectados por USB** activa o desactiva toda la función.
- **También cuando Bamboo Files está cerrado** mantiene un pequeño asistente, Bamboo Phones, en ejecución en segundo plano, para que un teléfono se abra en el Finder y en otras apps aunque Bamboo Files esté cerrado. Se inicia al iniciar sesión. macOS lo muestra en Ajustes del Sistema > General > Ítems de inicio y extensiones, en Permitir en segundo plano. Con el interruptor desactivado, los teléfonos solo se abren mientras Bamboo Files está abierto. Solo funciona con la copia de Bamboo Files de la carpeta Aplicaciones, para que una copia abierta desde la imagen de disco o desde Descargas no se abra en cada inicio de sesión.

Si el propio Droidmount está en ejecución, Bamboo Files le deja los teléfonos a él.

## Conectar

1. Conecta el teléfono y desbloquéalo. Android solo comparte sus archivos mientras el teléfono está desbloqueado.
2. En la notificación USB del teléfono, elige "Transferencia de archivos".
3. El teléfono aparece en Este Mac en la barra lateral, con un icono de teléfono y un botón de expulsión.

Un teléfono conectado para transferencia de archivos pero no abierto aparece en gris. Haz clic en él para ver por qué: macFUSE no está configurado, el teléfono está bloqueado o se ha expulsado. Después de expulsarlo, desconecta el teléfono y vuelve a conectarlo para abrirlo de nuevo.

## Copiar

Copia y mueve archivos al teléfono y desde él como con cualquier carpeta: arrástralos, usa F5 y F6 entre dos paneles o suéltalos sobre el teléfono en la barra lateral. Un teléfono solo guarda el contenido de un archivo, así que las etiquetas, los comentarios del Finder y los permisos no se copian en él. Las copias desde el teléfono conservan la fecha del archivo.

La velocidad depende del teléfono y del cable. Un cable USB 2 da aproximadamente de 5 a 20 MB/s.

Si un archivo no se puede enviar (el teléfono se ha bloqueado, su almacenamiento está lleno, el cable se ha soltado), no se pierde nada: se guarda una copia y una notificación lo indica. Haz clic con el botón derecho en el teléfono en la barra lateral y elige Mostrar archivos no enviados.

## Cambios hechos en el teléfono

El teléfono no avisa al Mac cuando cambian sus archivos. Bamboo comprueba cada pocos segundos una carpeta abierta del teléfono, lo que detecta los cambios hechos desde este Mac. El sistema de archivos del teléfono conserva la lista de una carpeta una vez que la ha leído, así que una foto hecha con el teléfono mientras está conectado puede no aparecer hasta que vuelvas a conectar el teléfono.

## Expulsar

Haz clic en el botón de expulsión junto al teléfono, o haz clic en él con el botón derecho y elige Expulsar. Bamboo no expulsa el teléfono mientras siga copiando a él o desde él. El teléfono sigue expulsado hasta que lo desconectes y vuelvas a conectarlo.
