# Archivos comprimidos

## Extraer

Haz clic con el botón derecho en un archivo comprimido > Extraer aquí, o Extraer en el otro panel con dos paneles. Con "Al hacer doble clic en un archivo comprimido, se extrae" activado en Ajustes > Archivos comprimidos, un doble clic hace lo mismo.

Bamboo extrae ZIP, tar (gz, bz2, xz), 7z, RAR, xar y cpio, también archivos cifrados y divididos. Un solo archivo comprimido (`log.txt.gz`, también bz2 y xz) se extrae como ese archivo. En un archivo dividido, abre la primera parte (`name.7z.001`); Bamboo lee el conjunto completo. Un archivo con un solo ítem dentro se extrae como ese ítem; varios ítems van a una carpeta con el nombre del archivo.

En un archivo cifrado, Bamboo pide la contraseña, y vuelve a pedirla si era incorrecta.

## Comprimir

Clic derecho > Comprimir en ZIP crea un archivo comprimido en el formato elegido en Ajustes > Archivos comprimidos. El nombre del comando indica cuál es. Comprimir con opciones… abre un cuadro de diálogo con el formato, una contraseña (escrita dos veces) y la división en partes. Los ítems con el mismo nombre de carpetas distintas se incluyen todos; el segundo lleva un número, por ejemplo report 2.pdf.

- ZIP conserva los detalles de macOS, como las etiquetas, y se abre en cualquier sitio.
- 7z y tar.xz crean los archivos más pequeños.
- Una contraseña cifra ZIP y 7z con AES-256. En 7z, Ajustes > Archivos comprimidos decide si los nombres de archivo también se ocultan.
- Los enlaces se guardan como enlaces en todos los formatos, no como los archivos a los que apuntan.
- La división (7z y ZIP) corta el archivo comprimido en partes de un tamaño dado o en un número de partes.

Bamboo no puede crear archivos RAR. Para eso hace falta la herramienta de pago de RARLAB.

## Contraseñas

Con "Recordar las contraseñas de archivos comprimidos en el llavero" activado, una contraseña que ha funcionado se guarda y se prueba primero la próxima vez. Olvidar contraseñas guardadas las elimina todas.

7z, RAR y los archivos cifrados los gestiona 7-Zip, que viene incluido en la app.
