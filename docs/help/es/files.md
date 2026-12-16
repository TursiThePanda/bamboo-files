# Trabajar con archivos

## Copiar, mover y pegar

Copia con ⌘C y pega con ⌘V. Para mover en lugar de copiar, usa ⌥⌘V (Mover aquí) donde pegarías, o corta antes con ⌘X. Arrastrar y soltar funciona dentro de Bamboo Files y desde y hacia otras apps. Con dos paneles, F5 copia la selección al otro panel y F6 la mueve.

Las copias y los traslados entran en una cola en la parte inferior de la ventana. Muestra el progreso y la velocidad, y tiene botones para pausar y detener. Se ejecuta una tarea cada vez, así que dos copias no compiten por un disco. Copiar en el mismo disco APFS crea un clon, que es instantáneo y no ocupa espacio adicional.

Cuando ya hay un archivo con el mismo nombre, Bamboo pregunta: Reemplazar, Omitir o Conservar ambos, con una casilla para hacer lo mismo con el resto.

Cuando un archivo de una carpeta no se puede copiar, la copia de esa carpeta se detiene y Bamboo elimina lo que había escrito, así que no queda ninguna carpeta copiada a medias. Un traslado nunca elimina el original antes de que haya llegado la copia completa.

Si mantienes un elemento arrastrado sobre una carpeta durante aproximadamente un segundo, la carpeta se abre y puedes soltar el elemento más adentro, como en el Finder.

## Seleccionar

Haz clic en un ítem para seleccionarlo. ⇧-clic selecciona todo hasta ese ítem, ⌘-clic añade o quita un ítem, ⌘A selecciona todo. También puedes arrastrar un rectángulo: en la vista Iconos empieza en un espacio vacío, en la vista Detalles empieza en cualquier punto de una fila salvo en el icono o el nombre. Un arrastre que empieza en el icono o el nombre mueve los archivos.

## Nuevo, renombrar, duplicar

- Carpeta nueva: ⇧⌘N. Archivo de texto nuevo: Archivo > Archivo de texto nuevo.
- Renombrar: F2, o clic derecho > Renombrar.
- Duplicar: ⌘D.
- Carpeta nueva con la selección: ⌃⌘N crea una carpeta junto a los ítems seleccionados y los traslada a ella.
- Copiar ruta: ⌥⌘C copia la ruta completa de los ítems seleccionados, o de la carpeta en la que estás.

## Renombrar muchos archivos a la vez

Selecciona varios ítems y pulsa F2 (Archivo > Renombrar 3 ítems…). ⇧F2 abre la misma hoja también para un solo ítem. Se abre una hoja con los pasos a la izquierda y todos los nombres antiguos y nuevos a la derecha. La parte del nombre que cambia aparece en color.

Añade tantos pasos como necesites. Se ejecutan desde arriba y puedes subirlos y bajarlos:

- **Buscar y reemplazar**: distinguiendo o no mayúsculas y minúsculas. Con Expresión regular activada, `$1` en el texto de reemplazo representa el primer grupo entre paréntesis.
- **Número**: por dónde empezar, cuánto sumar cada vez, cuántos dígitos, y si el número va antes del nombre, después o en su lugar. Los números siguen el orden en que está ordenada la carpeta.
- **Fecha**: el día en que se tomó una foto, o la fecha en que se modificó o se creó el archivo, en uno de cuatro formatos.
- **Mayúsculas y minúsculas**.
- **Añadir texto** al principio o al final.

La extensión no se toca, salvo que actives Cambiar también las extensiones. Un nombre que no se puede usar aparece en rojo, con el motivo al lado: un nombre vacío, un nombre que compartirían dos ítems, uno que ya está en la carpeta. Renombrar sigue desactivado hasta que todos los nombres son válidos.

Todo el cambio de nombres es un solo paso para Edición > Deshacer. Funciona en carpetas de este Mac y en discos montados, no en servidores SFTP, FTP y S3 ni en teléfonos, y tampoco en Recientes, etiquetas o resultados de búsqueda.

## Rotar imágenes

Clic derecho en una o varias imágenes > Rotar a la izquierda o Rotar a la derecha las gira sin abrir el visor. Como en el visor, solo cambia la orientación guardada en el archivo y la imagen no se vuelve a comprimir. Los comandos se ofrecen para archivos JPEG, HEIC, PNG, TIFF y Photoshop. Un ⌘Z deshace todas las imágenes que se giraron juntas. Si una imagen no se puede girar, un mensaje la nombra.

## Convertir imágenes

Clic derecho en una o varias imágenes > Convertir imagen… abre una ventana con el formato (JPEG, HEIC o PNG), la calidad, el tamaño (original, 640, 1280, 2560 píxeles o el lado más largo que elijas) y Quitar metadatos (EXIF, GPS), que viene desactivado. Cada resultado es un archivo nuevo junto al original, con un nombre como «photo 2.jpg»; el original nunca cambia. Las imágenes animadas y de varias páginas (GIF, APNG, páginas TIFF) y las fotos RAW se omiten, y la cola lo indica. Las imágenes las lee y las escribe el decodificador aislado, no la propia app.

## La Papelera

⌘⌫ traslada la selección a la Papelera, desde donde se puede devolver a su sitio. En un recurso compartido de red sin Papelera, Bamboo pregunta antes, porque los archivos se eliminarían definitivamente.

La Papelera de la barra lateral la abre. macOS solo deja mirar dentro de la Papelera a las apps con Acceso total al disco, así que Bamboo muestra un botón que abre la página correcta de Ajustes del Sistema. Activa Bamboo Files allí y vuelve a abrir la Papelera. Vaciar Papelera pregunta antes de eliminar nada. También vacía la Papelera de los demás discos conectados, y lo dice en la pregunta.

Los archivos de servidores SFTP, FTP y S3 no tienen Papelera: eliminarlos es permanente, y Bamboo lo avisa antes de eliminarlos.

## Etiquetas

Bamboo usa las etiquetas del Finder, guardadas con los archivos. Los archivos con etiquetas muestran puntos de color junto al nombre. Clic derecho > Etiquetas añade o quita una etiqueta. Las etiquetas de la barra lateral muestran todos los archivos con esa etiqueta. Ajustes > Etiquetas renombra las etiquetas y cambia sus colores.

## Obtener información

⌘I (y Obtener información en el menú Archivo y en el menú contextual) muestra [el inspector](inspector.md) junto a los archivos, con el archivo o la carpeta seleccionados. Si el inspector ya está a la vista, parpadea un momento. Tiene el tamaño, las fechas, la ubicación, el origen y los permisos: lectura, escritura y ejecución, lo mismo como número, el propietario, el grupo y el bloqueo. Sin selección muestra la carpeta actual. En servidores SFTP y FTP el inspector también cambia los permisos, si el servidor lo permite. La opción Obtener información del menú contextual solo aparece mientras el inspector está oculto.

## Deshacer

Edición > Deshacer (⌘Z) anula el último traslado a la Papelera, cambio de nombre, traslado, copia, duplicado, carpeta nueva o archivo de texto nuevo, como en el Finder. Lo mismo vale para el cambio de nombre de muchos archivos, los permisos cambiados y una imagen rotada en el visor. Edición > Rehacer (⇧⌘Z) lo vuelve a hacer. Deshacer una copia traslada las copias a la Papelera. Las operaciones en servidores SFTP, FTP y S3 no se pueden deshacer, porque un servidor no tiene Papelera.

## Abrir archivos

Retorno o un doble clic abre un archivo en su app por omisión. Clic derecho > Abrir con elige otra app. Las imágenes se abren en el visor de Bamboo Files; consulta [Imágenes](pictures.md). Un archivo de un servidor se descarga primero; consulta [Servidores y carpetas de red](servers.md) para ver cómo vuelven los cambios al servidor.
