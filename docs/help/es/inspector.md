# El inspector

⌥⌘P muestra el panel de vista previa a la derecha de la ventana. Arriba hay una vista previa del archivo seleccionado. Debajo está el inspector: lo que Bamboo Files sabe del archivo, en secciones. Haz clic en el título de una sección para contraerla; Bamboo Files recuerda cuáles has contraído.

Cada cambio que haces aquí (los permisos, el grupo, Bloqueado, Oculto, Ocultar extensión) es un paso para Edición > Deshacer (⌘Z).

## General

La carpeta en la que está el archivo, su tamaño con el número exacto de bytes, las fechas, cuándo se abrió por última vez y sus etiquetas. Dos opciones: **Ocultar extensión** oculta la parte del nombre que va después del punto, y **Oculto** oculta el propio archivo (⇧⌘. muestra los archivos ocultos).

En una carpeta, Bamboo Files cuenta lo que hay dentro: el número de ítems y cuánto espacio ocupan. Una carpeta grande tarda un rato y el número crece mientras cuenta.

En un archivo que vino de internet o de Mail, **Origen** muestra la dirección desde la que se descargó y la página que enlazaba a él, y qué app lo guardó y cuándo (Safari, Mail, Bamboo Files…), como Obtener información en el Finder. Solo se muestra, nunca se cambia, y un archivo sin estas marcas no tiene esa línea.

Con varios elementos seleccionados, el inspector muestra cuántos son, su tamaño total (las carpetas se cuentan) y la carpeta en la que están.

## Abrir con

La app que abre el archivo. Elija otra para abrir el archivo con ella, o para que sea la app de todos los archivos de este tipo.

## Permisos

Lectura, escritura y ejecución para el propietario, el grupo y todos, como casillas que marcar. Lo mismo como número: escribe 644 y pulsa Retorno. El grupo se elige entre los grupos a los que perteneces. **Bloqueado** protege el archivo de los cambios y de la Papelera. Cambiar el propietario requiere un administrador, así que Bamboo Files solo lo muestra.

En servidores SFTP y FTP también se pueden cambiar los permisos, si el servidor lo permite.

## Detalles según la clase de archivo

- Una imagen: su tamaño en píxeles, la cámara y el objetivo, la exposición, la apertura y el ISO, cuándo se tomó y el lugar. Haz clic en el lugar para abrirlo en Mapas.
- Un vídeo o una canción: duración, tamaño de la imagen, códecs, tasa de bits, título, artista y álbum.
- Un PDF: páginas, título, autor y si tiene contraseña.
- Una app: versión, el macOS que necesita y los procesadores en los que funciona.
- Un archivo de texto: líneas, palabras, codificación y finales de línea.

Los archivos de un servidor solo muestran General y Permisos.

## Suma de verificación

Una suma de verificación es una huella de un archivo. Un sitio web suele publicar una junto a una descarga, para que puedas comprobar que el archivo ha llegado entero.

1. Elige el algoritmo que indica el sitio web: SHA-256, SHA-512, SHA-1 o MD5.
2. Haz clic en Calcular. Un archivo grande tarda un rato; Detener lo interrumpe.
3. Pega la suma de verificación del sitio web en el campo que hay debajo del resultado. Bamboo Files dice si las dos coinciden.

Copiar pone el resultado en el portapapeles. MD5 y SHA-1 son antiguos: una coincidencia demuestra que el archivo no está dañado, pero no que nadie lo haya cambiado a propósito. Usa SHA-256 cuando el sitio web lo ofrezca.

## Time Machine

Cuando Time Machine hace copias de seguridad de este Mac, el inspector muestra las versiones anteriores del archivo o la carpeta seleccionados. El disco de copias tiene que estar conectado, y Bamboo Files necesita Acceso total al disco (consulta [Problemas y respuestas](troubleshooting.md)).

Haz clic en Mostrar versiones. Cada versión tiene su fecha y su tamaño, y la que es igual al archivo tal como está ahora lleva la marca Igual que ahora. Cada versión tiene tres botones pequeños; deja el puntero sobre uno para ver su nombre:

- **Abrir** muestra esa versión sin cambiar nada.
- **Restaurar como copia** pone la versión antigua junto al archivo, con un nombre nuevo.
- **Reemplazar** pone la versión antigua en el lugar del archivo, después de preguntar. El archivo que estaba allí va a la Papelera.

Las dos acciones se pueden deshacer con ⌘Z. Una carpeta grande tarda un rato en restaurarse; Detener lo interrumpe y elimina lo que se había escrito hasta ese momento.

Clic derecho en un archivo o una carpeta de este Mac > Mostrar versiones anteriores abre el panel de vista previa sobre él con esta sección desplegada y enumera las versiones enseguida.
