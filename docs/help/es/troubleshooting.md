# Problemas y respuestas

## macOS dice que Bamboo Files no se puede abrir

Bamboo Files no está firmado con un certificado de desarrollador de Apple de pago, así que macOS lo bloquea la primera vez. Abre Ajustes del Sistema > Privacidad y seguridad, desplázate hasta el mensaje sobre Bamboo Files y haz clic en Abrir igualmente. Solo hace falta una vez; las actualizaciones se abren sin esto.

## macOS pregunta una y otra vez si Bamboo Files puede abrir una carpeta

macOS protege Escritorio, Documentos, Descargas, iCloud Drive y otras unidades en la nube, los discos de red y los discos externos. Sin Acceso total al disco, pregunta la primera vez que Bamboo Files abre cada uno de ellos. Para responder una sola vez por todos, abre Ajustes > General > Acceso a los archivos y haz clic en Activar…, o ve a Ajustes del Sistema > Privacidad y seguridad > Acceso total al disco y activa Bamboo Files. Puede que macOS te pida volver a abrir Bamboo Files.

El acceso total al disco supone confiar en todo lo que se ejecuta con tu cuenta. Bamboo Files no está firmado con un certificado de pago de Apple, así que macOS no puede distinguirlo de otro programa que se haga pasar por Bamboo Files. Activa el acceso total al disco solo si también confías en los demás programas que instalas.

El permiso se mantiene cuando Bamboo Files se actualiza. Bamboo Files lo ofrece una vez, la primera vez que se abre.

## La Papelera parece vacía o dice que necesita acceso

macOS solo muestra la Papelera a las apps con Acceso total al disco. Actívalo como se describe arriba y vuelve a abrir la Papelera.

## Un recurso compartido de red no se vuelve a conectar

Comprueba que "Conectar al iniciar Bamboo y volver a conectar tras el reposo o un cambio de red" está activado para el servidor (haz clic en él con el botón derecho en la barra lateral > Editar…). Bamboo solo vuelve a conectar mientras está abierto. Si el servidor está en la red de tu casa y estás fuera, primero hay que conectar una VPN.

## SFTP pide la contraseña cada vez

Bamboo usa el ssh del Mac. Configura una clave (`ssh-keygen` y luego `ssh-copy-id user@host`) y ssh iniciará sesión sin contraseña, tanto en Bamboo como en Terminal. Una contraseña guardada en el cuadro de diálogo de conexión se guarda en el llavero.

## FTPS rechaza el certificado

El Mac no confía en un NAS o router con su propio certificado. Edita el servidor y marca "Aceptar un certificado autofirmado". Hazlo solo con tus propios dispositivos.

## "Mostrar en Finder" en otra app sigue abriendo el Finder

Después de activar "Abrir “Mostrar en Finder” en Bamboo Files", sal de la otra app y vuelve a abrirla. Las apps leen el ajuste al iniciarse.

## Otra cosa

Infórmalo en <https://github.com/TursiThePanda/bamboo-files/issues> con lo que hiciste, lo que pasó y la versión que aparece en Bamboo Files > Acerca de Bamboo Files.
