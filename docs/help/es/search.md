# Buscar

⌘F, o la lupa al final de la ruta, convierte la barra de ruta en un campo de búsqueda. Escribe parte de un nombre. Bamboo busca en la carpeta en la que estás y en todas las carpetas que contiene, sin distinguir mayúsculas ni acentos, y actualiza los resultados mientras escribes.

En los discos de tu Mac, la búsqueda usa el índice de Spotlight y es instantánea. Las carpetas que Spotlight no ha indexado (recursos compartidos de red, carpetas ocultas, discos excluidos del índice) las recorre Bamboo por su cuenta, lo que tarda más.

Esc o la ✕ del campo vuelve a la carpeta. Atrás también vuelve a la carpeta en la que buscaste.

## En servidores (SFTP, FTP, S3)

En un servidor SFTP, FTP o S3 no hay nada indexado, así que Bamboo se lo pregunta al servidor. Escribir en el campo de búsqueda solo filtra la carpeta en la que estás, mientras escribes. Intro, o el botón Buscar también en subcarpetas, busca además en las carpetas de debajo; los resultados aparecen según llegan, con la carpeta en la que están, y una barra bajo la lista muestra el avance y Cancelar (Esc hace lo mismo).

Para que una búsqueda no dure para siempre ni sature el servidor, se detiene en estos límites: carpetas de hasta 12 niveles de profundidad, 5.000 carpetas, 2.000 resultados y 3 minutos. En S3 no hay carpetas que recorrer: Bamboo lee la lista de archivos por páginas (de 1.000 archivos) y se detiene tras 200 páginas. Cuando una búsqueda se detiene en un límite o no se pudo leer una carpeta, la línea bajo la lista dice Incompleta y por qué, y Continuar sigue donde se quedó. Las carpetas que no se pudieron leer se omiten y se cuentan.

Un servidor FTP se busca por una segunda conexión, así que la carpeta que estás viendo sigue utilizable. Si el servidor no permite una segunda conexión, Bamboo pregunta si la búsqueda puede usar la del panel; el panel y sus transferencias esperan entonces a que acabe la búsqueda.

En S3 cada 1.000 archivos listados es una petición, y con almacenamiento de pago las peticiones cuestan un poco. Por eso buscar en todo un bucket se pregunta primero; es más barato abrir antes una carpeta del bucket y buscar en ella.

Los teléfonos (MTP) no tienen búsqueda.

## Búsquedas guardadas

El + junto a la lupa del campo de búsqueda (Guardar búsqueda) conserva la búsqueda en la barra lateral. Bamboo pide un nombre y ofrece el texto y la carpeta como punto de partida. La búsqueda aparece en la sección Búsquedas de la barra lateral y un clic la repite en la misma carpeta. Solo se guardan el texto y la carpeta, así que los resultados se cuentan de nuevo cada vez. Una búsqueda en un servidor guarda la dirección de la carpeta (protocolo, usuario, host, puerto y ruta), nunca una contraseña ni una clave. Un clic conecta primero con el servidor, abre la carpeta e inicia la búsqueda al instante; si la conexión falla, el error se muestra como al abrir la carpeta y no se inicia ninguna búsqueda. El mismo texto en la misma carpeta de dos servidores son dos búsquedas.

Con clic derecho en una búsqueda guardada tienes Abrir en una pestaña nueva, Renombrar y Quitar de Búsquedas; arrastra para reordenar. Cuando la carpeta no está disponible, por ejemplo un disco desconectado, la búsqueda se ve atenuada. La sección aparece cuando has guardado una búsqueda, y se puede ocultar en Ajustes > Barra lateral.
