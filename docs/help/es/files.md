# Trabajar con archivos

## Copiar, mover y pegar

Copia con ⌘C y pega con ⌘V. Para mover en lugar de copiar, usa ⌥⌘V (Mover aquí) donde pegarías, o corta antes con ⌘X. Arrastrar y soltar funciona dentro de Bamboo Files y desde y hacia otras apps. Con dos paneles, F5 copia la selección al otro panel y F6 la mueve.

Las copias y los traslados entran en una cola en la parte inferior de la ventana. Muestra el progreso y la velocidad, y tiene botones para pausar y detener. Se ejecuta una tarea cada vez, así que dos copias no compiten por un disco. Copiar en el mismo disco APFS crea un clon, que es instantáneo y no ocupa espacio adicional.

Cuando ya hay un archivo con el mismo nombre, Bamboo pregunta: Reemplazar, Omitir o Conservar ambos, con una casilla para hacer lo mismo con el resto.

## Nuevo, renombrar, duplicar

- Carpeta nueva: ⇧⌘N. Archivo de texto nuevo: Archivo > Archivo de texto nuevo.
- Renombrar: F2, o clic derecho > Renombrar.
- Duplicar: ⇧⌘D.
- Copiar ruta: ⌥⌘C copia la ruta completa de los ítems seleccionados, o de la carpeta en la que estás.

## La Papelera

⌘⌫ traslada la selección a la Papelera, desde donde se puede devolver a su sitio. En un recurso compartido de red sin Papelera, Bamboo pregunta antes, porque los archivos se eliminarían definitivamente.

La Papelera de la barra lateral la abre. macOS solo deja mirar dentro de la Papelera a las apps con Acceso total al disco, así que Bamboo muestra un botón que abre la página correcta de Ajustes del Sistema. Activa Bamboo Files allí y vuelve a abrir la Papelera. Vaciar Papelera pregunta antes de eliminar nada.

Los archivos de servidores SFTP, FTP y S3 no tienen Papelera: eliminarlos es permanente, y Bamboo lo avisa antes de eliminarlos.

## Etiquetas

Bamboo usa las etiquetas del Finder, guardadas con los archivos. Los archivos con etiquetas muestran puntos de color junto al nombre. Clic derecho > Etiquetas añade o quita una etiqueta. Las etiquetas de la barra lateral muestran todos los archivos con esa etiqueta. Ajustes > Etiquetas renombra las etiquetas y cambia sus colores.

## Obtener información

⌘I abre Obtener información para la selección: tamaño, fechas, ubicación y los permisos: lectura, escritura y ejecución, lo mismo como número, el propietario, el grupo y el bloqueo. En servidores SFTP y FTP, Obtener información también cambia los permisos, si el servidor lo permite.

## Deshacer

Edición > Deshacer (⌘Z) anula el último traslado a la Papelera, cambio de nombre, traslado, copia, duplicado, carpeta nueva o archivo de texto nuevo, como en el Finder. Edición > Rehacer (⇧⌘Z) lo vuelve a hacer. Deshacer una copia traslada las copias a la Papelera. Las operaciones en servidores SFTP, FTP y S3 no se pueden deshacer, porque un servidor no tiene Papelera.

## Abrir archivos

Retorno o un doble clic abre un archivo en su app por omisión. Clic derecho > Abrir con elige otra app. Un archivo de un servidor se descarga primero; consulta [Servidores y carpetas de red](servers.md) para ver cómo vuelven los cambios al servidor.
