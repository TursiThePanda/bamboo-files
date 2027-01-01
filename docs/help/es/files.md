# Trabajar con archivos

## Copiar, mover y pegar

Copia con ⌘C y pega con ⌘V. Para mover en lugar de copiar, usa ⌥⌘V (Mover aquí) donde pegarías, o corta antes con ⌘X. Arrastrar y soltar funciona dentro de Bamboo Files y desde y hacia otras apps. Con dos paneles, F5 copia la selección al otro panel y F6 la mueve.

Las copias y los traslados entran en una cola en la parte inferior de la ventana. Muestra el progreso y la velocidad, y tiene botones para pausar y detener. Se ejecuta una tarea cada vez, así que dos copias no compiten por un disco; solo abrir y guardar un archivo de un servidor no espera a que termine. Una copia recibe su nombre cuando está completa; hasta entonces es un archivo oculto. Copiar en el mismo disco APFS crea un clon, que es instantáneo y no ocupa espacio adicional.

Cuando ya hay un elemento con el mismo nombre, Bamboo pregunta: **Reemplazar**, **Omitir** o **Conservar ambos**. Si dos carpetas tienen el mismo nombre, también se ofrece **Combinar**: conserva lo que solo está en la carpeta existente, mientras que Reemplazar manda toda la carpeta existente a la Papelera. Omitir aparece cuando se copian varios elementos, también dentro de la única carpeta que combinas. El diálogo muestra ambos elementos lado a lado: vista previa, tamaño y fecha de cada uno, con el más nuevo y el más grande marcados (en un servidor, lo que da su listado). **Aplicar a todo** hace lo mismo con el resto del trabajo; las carpetas que no se pueden combinar se preguntan siempre de nuevo. También se vuelve a preguntar por un Reemplazar elegido donde hay Papelera cuando el trabajo llega a un lugar sin ella; lo mismo vale para *Reemplazar solo los más antiguos*, más abajo. El menú **Para todos** fija en su lugar una regla para cada conflicto: *Preguntar siempre*, *Reemplazar solo los más antiguos* u *Omitir los iguales* (mismo tamaño y fecha). La regla en vigor se muestra la próxima vez, y *Preguntar siempre* la anula. En un servidor o recurso compartido sin Papelera, Reemplazar elimina el elemento existente para siempre y no se puede deshacer; el diálogo lo dice, y entonces Retorno significa Conservar ambos. Esc siempre cancela.

Cuando un archivo de una carpeta no se puede copiar, la copia de esa carpeta se detiene y Bamboo elimina lo que había escrito, así que no queda ninguna carpeta copiada a medias. Un traslado nunca elimina el original antes de que haya llegado la copia completa.

Una carpeta de un servidor es la excepción: un elemento que el servidor niega (un enlace que no lleva a ninguna parte, un archivo que no puedes leer) se omite y se nombra al final, y el resto se copia. Al mover, ese elemento se queda en el servidor.

Si mantienes un elemento arrastrado sobre una carpeta durante aproximadamente un segundo, la carpeta se abre y puedes soltar el elemento más adentro, como en el Finder.

## Seleccionar

Haz clic en un ítem para seleccionarlo. ⇧-clic selecciona todo hasta ese ítem, ⌘-clic añade o quita un ítem, ⌘A selecciona todo. También puedes arrastrar un rectángulo: en la vista Iconos empieza en un espacio vacío, en la vista Detalles empieza en cualquier punto de una fila salvo en el icono o el nombre. Un arrastre que empieza en el icono o el nombre mueve los archivos.

## Nuevo, renombrar, duplicar

- Carpeta nueva: ⇧⌘N. Archivo de texto nuevo: Archivo > Archivo de texto nuevo.
- Renombrar: F2, o clic derecho > Renombrar. Si el nuevo nombre quitara o cambiara la extensión (stary.zip a zprava), Bamboo pregunta como el Finder: mantener la extensión (Return), usar el nuevo nombre o Cancelar (Esc). No pregunta en carpetas ni si solo cambian las mayúsculas de la extensión.
- Duplicar: ⌘D.
- Carpeta nueva con la selección: ⌃⌘N crea una carpeta junto a los ítems seleccionados y los traslada a ella.
- Copiar ruta: ⌥⌘C copia la ruta completa de los ítems seleccionados, o de la carpeta en la que estás.

## Renombrar muchos archivos a la vez

Selecciona varios ítems y pulsa F2 (Archivo > Renombrar 3 ítems…). ⇧F2 abre la misma hoja también para un solo ítem. Se abre una hoja con los pasos arriba y, debajo, una tabla con todos los nombres antiguos y nuevos. La parte del nombre que cambia aparece en color.

Añade tantos pasos como necesites. Se ejecutan desde arriba y puedes subirlos y bajarlos:

- **Buscar y reemplazar**: distinguiendo o no mayúsculas y minúsculas. Con Expresión regular activada, `$1` en el texto de reemplazo representa el primer grupo entre paréntesis.
- **Número**: por dónde empezar, cuánto sumar cada vez, cuántos dígitos, y si el número va antes del nombre, después o en su lugar. Los números siguen el orden en que está ordenada la carpeta.
- **Fecha**: el día en que se tomó una foto, o la fecha en que se modificó o se creó el archivo, en uno de cuatro formatos.
- **Mayúsculas y minúsculas**.
- **Añadir texto** al principio o al final.

Bajo los pasos, **Reglas** guarda pasos con un nombre: *Guardar pasos como…* guarda los pasos actuales, una regla guardada de la lista vuelve a poner sus pasos, y *Renombrar regla* y *Eliminar regla* modifican la lista. Guardar con un nombre ya usado pregunta antes de reemplazar los pasos, y Eliminar regla también pregunta. Las reglas se guardan solo en este Mac.

La extensión no se toca, salvo que actives Cambiar también las extensiones. Un nombre que no se puede usar aparece en rojo, con el motivo al lado: un nombre vacío, un nombre que compartirían dos ítems, uno que ya está en la carpeta. Renombrar sigue desactivado hasta que todos los nombres son válidos.

Todo el cambio de nombres es un solo paso para Edición > Deshacer. Funciona en carpetas de este Mac y en discos montados, no en servidores SFTP, FTP y S3 ni en teléfonos, y tampoco en Recientes, etiquetas o resultados de búsqueda.

## Rotar imágenes

Clic derecho en una o varias imágenes > Rotar a la izquierda o Rotar a la derecha las gira sin abrir el visor. Como en el visor, solo cambia la orientación guardada en el archivo y la imagen no se vuelve a comprimir. Los comandos se ofrecen para archivos JPEG, HEIC, PNG, TIFF y Photoshop. Un ⌘Z deshace todas las imágenes que se giraron juntas. Si una imagen no se puede girar, un mensaje la nombra.

## Convertir imágenes

Clic derecho en una o varias imágenes > Convertir imagen… abre una ventana con el formato (JPEG, HEIC o PNG), la calidad, el tamaño (original, 640, 1280, 2560 píxeles o el lado más largo que elijas) y Quitar metadatos (EXIF, GPS), que viene desactivado. Cada resultado es un archivo nuevo junto al original, con un nombre como «photo 2.jpg»; el original nunca cambia. Las imágenes animadas y de varias páginas (GIF, APNG, páginas TIFF) y las fotos RAW se omiten, y la cola lo indica. Las imágenes las lee y las escribe el decodificador aislado, no la propia app.

## La Papelera

⌘⌫ traslada la selección a la Papelera, desde donde se puede devolver a su sitio. En un recurso compartido de red sin Papelera, Bamboo pregunta antes, porque los archivos se eliminarían definitivamente. Donde una eliminación no se puede deshacer, la opción predeterminada de la pregunta es Cancelar: tanto Retorno como Esc cancelan.

La Papelera de la barra lateral la abre. macOS solo deja mirar dentro de la Papelera a las apps con Acceso total al disco, así que Bamboo muestra un botón que abre la página correcta de Ajustes del Sistema. Activa Bamboo Files allí y vuelve a abrir la Papelera. Vaciar Papelera pregunta antes de eliminar nada. También vacía la Papelera de los demás discos conectados, y lo dice en la pregunta. Un disco que tarda más de dos segundos en responder, por ejemplo porque tiene que arrancar, queda fuera; vuelve a vaciar la Papelera cuando esté listo.

Los archivos de servidores SFTP, FTP y S3 no tienen Papelera: eliminarlos es permanente, y Bamboo lo avisa antes de eliminarlos.

## Etiquetas

Bamboo usa las etiquetas del Finder, guardadas con los archivos. Los archivos con etiquetas muestran puntos de color junto al nombre. Clic derecho > Etiquetas añade o quita una etiqueta. Las etiquetas de la barra lateral muestran todos los archivos con esa etiqueta. Ajustes > Etiquetas renombra las etiquetas y cambia sus colores.

## Obtener información

⌘I (y Obtener información en el menú Archivo y en el menú contextual) muestra [el inspector](inspector.md) junto a los archivos, con el archivo o la carpeta seleccionados. Al pulsarlo otra vez, el inspector se oculta. Tiene el tamaño, las fechas, la ubicación, el origen y los permisos: lectura, escritura y ejecución, lo mismo como número, el propietario, el grupo y el bloqueo. Sin selección muestra la carpeta actual. En servidores SFTP y FTP el inspector también cambia los permisos, si el servidor lo permite. Mientras está a la vista, la opción se llama Ocultar información.

## Deshacer

Edición > Deshacer (⌘Z) anula el último traslado a la Papelera, cambio de nombre, traslado, copia, duplicado, carpeta nueva o archivo de texto nuevo, como en el Finder. Lo mismo vale para el cambio de nombre de muchos archivos, los permisos cambiados y una imagen rotada en el visor. Edición > Rehacer (⇧⌘Z) lo vuelve a hacer. Deshacer una copia traslada las copias a la Papelera. Las operaciones en servidores SFTP, FTP y S3 no se pueden deshacer, porque un servidor no tiene Papelera.

## Abrir archivos

Retorno o un doble clic abre un archivo en su app por omisión. Clic derecho > Abrir con elige otra app. Las imágenes se abren en el visor de Bamboo Files; consulta [Imágenes](pictures.md). Un archivo de un servidor se descarga primero; consulta [Servidores y carpetas de red](servers.md) para ver cómo vuelven los cambios al servidor.

## Mapa de espacio

Haz clic derecho en una carpeta, un disco o un favorito y elige **Mostrar mapa de espacio** (o el mismo comando del menú Archivo) para ver qué ocupa el espacio. Cada elemento de la carpeta es una tarjeta: cuanto mayor es la tarjeta, más espacio ocupa en el disco, la mayor arriba a la izquierda. La tarjeta de una carpeta tiene un encabezado con su nombre y tamaño y muestra lo que contiene; ábrela para ir más a fondo. Los siete primeros elementos tienen un color cada uno, el mismo que en la lista junto al mapa; el resto es gris. El mapa se va llenando mientras Bamboo cuenta; el botón Detener del encabezado de la ventana termina el recuento antes de tiempo y conserva lo encontrado, **Volver a analizar** empieza de nuevo.

Pasa el ratón sobre una pieza para ver en un globo su nombre, ubicación, tamaño y proporción; su línea en la lista también se ilumina, y al revés. Haz clic en una carpeta para abrirla y en un archivo para ver su ruta y tamaño bajo el mapa, igual en el mapa y en la lista. El botón Subir, Esc o un paso de la ruta sobre el mapa vuelven atrás. Una tarjeta de **Elementos más pequeños** representa muchos elementos demasiado pequeños para dibujarlos. Haz clic derecho en cualquier cosa, también en el encabezado de una tarjeta, para **Mostrar en la carpeta contenedora**, **Mostrar en Finder** y **Trasladar a la Papelera**. Mover a la papelera se puede deshacer con Edición > Deshacer, y el mapa vuelve a sumar los tamaños sin un nuevo análisis.

Junto al mapa hay una lista de los elementos más grandes de la carpeta mostrada, con su tamaño y proporción. Muestra los mismos elementos que el mapa y está pensada para VoiceOver: cada línea dice el nombre, el tipo, el tamaño y la proporción, y la acción Abrir entra en una carpeta.

El total puede diferir del que muestra Finder. Bamboo suma lo que los archivos ocupan en el disco. En un disco APFS, los clones (copias que comparten datos) y las instantáneas pueden contarse dos veces, y un archivo con varios nombres se cuenta una vez. Tome las cifras como una buena guía de adónde fue el espacio, no como un balance exacto.

Algunas carpetas no se pueden leer sin **Acceso total al disco**. Sin él, el mapa dice cuántas quedaron cerradas y ofrece un botón que abre Ajustes del Sistema; active allí Bamboo Files y vuelva a analizar. Bamboo Files no puede activarlo por sí mismo. Si ya está activado, algunas carpetas del sistema siguen cerradas porque macOS las protege de todas las apps. El mapa lo dice y no vuelve a pedir el acceso; es normal, y el aviso se puede cerrar.
