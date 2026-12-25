# Teléfonos Android

Bamboo Files abre un teléfono Android conectado por USB. Un Mac no puede leer por sí solo los archivos de un teléfono Android: Android los comparte mediante MTP, que macOS no entiende. Bamboo Files abre el teléfono de una de estas dos formas:

- **En Bamboo Files.** Bamboo se comunica directamente con el teléfono. No hace falta instalar nada más, pero solo Bamboo Files ve el teléfono; el Finder y las demás apps no.
- **Como disco.** El teléfono se convierte en un disco, como una memoria USB, que también ven el Finder y las demás apps. Para ello hace falta macFUSE, un complemento gratuito que permite a las apps mostrar otros tipos de discos. Bamboo Files incluye para esto la parte de teléfonos de [Droidmount](<https://github.com/TursiThePanda/droidmount>). Si el propio Droidmount está en ejecución, Bamboo Files le deja el disco a él.

Solo una app puede usar un teléfono a la vez. Cuando el teléfono puede abrirse como disco, el disco tiene prioridad: Bamboo Files libera el teléfono en cuanto el disco está listo, y una pestaña que mostraba el teléfono pasa a la misma carpeta en el disco.

## Conectar

1. Conecta el teléfono y desbloquéalo. Android solo comparte sus archivos mientras el teléfono está desbloqueado.
2. En la notificación USB del teléfono, elige "Transferencia de archivos".
3. El teléfono aparece en Este Mac en la barra lateral, con un icono de teléfono y su nombre. Haz clic en él para abrirlo.

Mientras Bamboo Files usa el teléfono, este tiene un botón de expulsión.

Si el teléfono está configurado para abrirse como disco, aparece en gris hasta que el disco está listo, lo que puede tardar hasta un minuto. Haz clic en él para ver por qué está esperando, o elige Explorar en Bamboo Files para abrirlo enseguida. Bamboo Files conserva entonces el teléfono hasta que lo expulses o lo desconectes, y mientras tanto el disco no se abre.

Si el teléfono no se abre, comprueba que esté desbloqueado y en "Transferencia de archivos", y que ninguna otra app lo esté usando (Android File Transfer, OpenMTP o Droidmount con el teléfono ya abierto como disco).

## Configurar el disco (opcional)

Para abrir los teléfonos como disco, abre Ajustes > Teléfonos > Teléfonos Android > Configurar…

1. Haz clic en Instalar macFUSE. Bamboo Files descarga el instalador oficial, comprueba que su desarrollador lo ha firmado y que Apple lo ha revisado, y lo abre. El instalador te pide la contraseña una vez.
2. Haz clic en Abrir Ajustes del Sistema. Cambia la lista a "Por categoría", haz clic en ⓘ junto a "Extensiones del sistema de archivos" y activa macFUSE y macFUSE (local).

Cuando los dos pasos muestran una marca de verificación, conecta el teléfono. Sin macFUSE, los teléfonos siguen abriéndose en Bamboo Files.

macFUSE se puede eliminar en cualquier momento con su propio desinstalador, en /Library/Filesystems/macfuse.fs/Contents/Resources.

## Ajustes

En Ajustes > Teléfonos > Teléfonos Android:

- **Abrir teléfonos Android como disco** activa o desactiva el disco. Si está desactivado, los teléfonos se abren en Bamboo Files.
- **También cuando Bamboo Files está cerrado** mantiene un pequeño asistente, Bamboo Phones, en ejecución en segundo plano, para que un teléfono se abra como disco en el Finder y en otras apps aunque Bamboo Files esté cerrado. Se inicia al iniciar sesión. macOS lo muestra en Ajustes del Sistema > General > Ítems de inicio y extensiones, en Permitir en segundo plano. Con el interruptor desactivado, los teléfonos solo se abren como disco mientras Bamboo Files está abierto. Solo funciona con la copia de Bamboo Files de la carpeta Aplicaciones, para que una copia abierta desde la imagen de disco o desde Descargas no se abra en cada inicio de sesión.

## Copiar

Copia y mueve archivos al teléfono y desde él como con cualquier carpeta: arrástralos, usa F5 y F6 entre dos paneles o suéltalos sobre el teléfono en la barra lateral. Un teléfono solo guarda el contenido de un archivo, así que las etiquetas, los comentarios del Finder y los permisos no se copian en él. El teléfono no tiene Papelera: los archivos eliminados desaparecen para siempre, y Bamboo Files lo avisa antes de eliminarlos. Para Android, Report.txt y report.txt son el mismo nombre, así que Bamboo Files no copia un archivo sobre otro cuyo nombre solo se diferencia en las mayúsculas. Se detiene y lo indica.

La velocidad depende del teléfono y del cable. Un cable USB 2 da aproximadamente de 5 a 20 MB/s.

Cuando el teléfono está abierto como disco y un archivo no se puede enviar (el teléfono se ha bloqueado, su almacenamiento está lleno, el cable se ha soltado), no se pierde nada: se guarda una copia y una notificación lo indica. Haz clic con el botón derecho en el teléfono en la barra lateral y elige Mostrar archivos no enviados.

## Miniaturas

Cuando Bamboo Files muestra el propio teléfono (no como disco), las fotos y los vídeos muestran una imagen pequeña en lugar del icono del archivo, desde un tamaño de icono de 32 puntos, en la lista y en la vista de Iconos.

- **Fotos** (JPG, PNG, GIF, BMP, WebP, HEIC, HEIF, DNG): muestran la imagen pequeña que el teléfono guarda para ellas.
- **Vídeos** (MP4, M4V, MOV, 3GP): muestran un fotograma. Bamboo Files lee solo las pocas partes del vídeo que necesita, nunca el archivo entero.

Solo las filas que se ven reciben miniatura, un momento después de dejar de desplazarse, y una miniatura que no se carga se intenta una vez más. Esperan mientras copias al teléfono o desde él, y todo lo que pides (abrir una carpeta, copiar) va primero.

Algunos archivos conservan su icono: otros tipos de vídeo (MKV, WebM, AVI), archivos para los que el teléfono no tiene imagen pequeña, archivos dañados y vídeos demasiado grandes o lentos para leerlos rápido. Un teléfono bloqueado o desconectado muestra solo iconos.

Las imágenes pequeñas se guardan en el Mac, en ~/Library/Caches/cz.red-panda.bamboo/phone-thumbs, hasta 200 MB; las más antiguas se borran primero. Muestran lo que hay en tus fotos. Para borrarlas todas, elige Ajustes > Teléfonos > Borrar miniaturas del teléfono.

## Cambios hechos en el teléfono

El teléfono no avisa al Mac cuando cambian sus archivos. En Bamboo Files, vuelve a cargar la carpeta (⌘R) para ver una foto hecha con el teléfono mientras está conectado.

En el disco, Bamboo comprueba cada pocos segundos una carpeta abierta del teléfono, lo que detecta los cambios hechos desde este Mac. El sistema de archivos del teléfono conserva la lista de una carpeta una vez que la ha leído, así que una foto hecha con el teléfono mientras está conectado puede no aparecer hasta que vuelvas a conectar el teléfono.

## Expulsar

Haz clic en el botón de expulsión junto al teléfono, o haz clic en él con el botón derecho y elige Expulsar. Bamboo no expulsa el teléfono mientras siga copiando a él o desde él.

Si el teléfono estaba abierto en Bamboo Files, sus pestañas pasan a tu carpeta de inicio, y un clic en el teléfono lo vuelve a abrir. Un disco sigue expulsado hasta que desconectes el teléfono y vuelvas a conectarlo.

Si ninguna pestaña muestra el teléfono durante 30 segundos, Bamboo Files lo libera por sí solo para que otra app pueda usarlo.
