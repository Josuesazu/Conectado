# Conectado

App para la barra de menús de macOS que muestra una animación cada vez que conectas (o desconectas) un dispositivo, al estilo de la tarjeta de los AirPods en el iPhone.

Detecta:
- **Bluetooth**: AirPods, auriculares, teclados, ratones, mandos… Usa el nombre que les pusiste ("AirPods Pro de Josu") y muestra la batería cuando está disponible (izquierdo / derecho / estuche en AirPods). iPhone, iPad y Mac se ignoran porque se conectan solos por Handoff.
- **USB**: memorias, discos, teclados, ratones, cámaras, micrófonos, iPhone/iPad por cable… (los hubs se ignoran). Los nombres en mayúsculas se limpian ("G513 RGB MECHANICAL GAMING KEYBOARD" → "Logitech G513 Keyboard").
- **Receptores Logitech (Lightspeed / Unifying / Bolt)**: pregunta al receptor por HID++ el nombre real del ratón o teclado, su tipo y su batería, y avisa también cuando lo enciendes o apagas aunque el receptor siga enchufado.
- **Pantallas externas**: la tarjeta espera 5 s tras el último cambio de pantallas, para que macOS termine de reorganizar los escritorios. Lo que llega a la vez por USB (p. ej. el hub del monitor) espera y sale después del monitor.

### Varios a la vez → una tarjeta con lista
Si llegan varios dispositivos casi juntos (p. ej. al enchufar un hub o un monitor con USB), se agrupan en **una sola tarjeta con la lista**: iconos apilados, "N dispositivos conectados" y una fila por dispositivo (con su batería si la tiene).
- Espera 0,8 s desde el último aviso (máx. 3 s) para reunirlos.
- Si alguno llega tarde (el ratón por su receptor, los audífonos…), se añade a la lista en vivo durante los primeros 2,5 s.
- Con las desconexiones igual. Los avisos de batería baja siempre van aparte.

### Marca
Junto al nombre sale una **etiqueta con la marca** en su color (LOGITECH, APPLE, SONY, ASUS…), y el nombre se acorta para no repetirla ("G502 Lightspeed Mouse"). El icono del tipo de dispositivo se mantiene. La marca se deduce del nombre y, en los monitores, del fabricante que indica la propia pantalla. No se descarga nada de internet.

### Nombre de los monitores
Si un monitor se llama con un código de modelo ("VG27AQL3A"), la app lo muestra como **"Monitor 27″"** (pulgadas calculadas del tamaño real de la pantalla), con la marca en la etiqueta.

Para cambiar el nombre también en macOS, con el monitor conectado:

    sudo ./herramientas/renombrar-monitor.sh "Monitor 27"

Crea un *override* de pantalla en `/Library/Displays` (se deshace con `--deshacer`). Después hay que reconectar el monitor o reiniciar.

### Batería del iPhone usado como cámara
Cuando usas el iPhone como cámara, macOS recibe su batería (propiedades internas de AVFoundation, `batteryLevel` / `batteryState`, que podrían cambiar en otra versión de macOS). Conectado la enseña en la vista previa y la usa para los avisos de batería baja (10 % y 5 %).

### Vista previa al usar una cámara
Cuando una app (FaceTime, Zoom, Photo Booth…) empieza a usar una cámara externa (el iPhone como cámara de Continuidad, una webcam USB…) se abre una ventana con estilo de notificación y la **imagen en directo**, con la batería del iPhone si la hay. Se puede **cambiar de tamaño** con el tirador de la esquina inferior izquierda (mantiene 16:9), **mover** arrastrando la cabecera y **minimizar** con el botón −: queda solo un botón de cámara (con la batería como anillo) que la vuelve a abrir al pulsarlo. Se cierra sola cuando se cierra la app que la estaba usando (o cuando macOS indica que ya no la usa), al pulsar la × o si la cámara se desconecta; minimizada, se cierra en cuanto la cámara deja de usarse. Nunca corta la imagen para comprobarlo. Se puede arrastrar. Con No molestar no se abre sola. Se desactiva en el menú ("Vista previa al usar una cámara") y se puede probar en Probar animación → Vista previa de cámara.

### Al desbloquear el Mac
Al desbloquear sale una tarjeta con el estado del Mac: **batería** (y si está cargando o el tiempo que queda) y el **nombre de la red Wi‑Fi**. Sin sonido. Se puede desactivar en el menú ("Batería y Wi‑Fi al desbloquear").
- macOS solo da el nombre de la red a las apps con permiso de **Ubicación**; sin él, pone "Wi‑Fi conectado".
- `--demo-unlock` la muestra al abrir la app.

### No molestar / Concentración
Si tienes activado No molestar (o cualquier modo de Concentración), los avisos salen siempre como **notificación discreta** (arriba a la derecha, sea cual sea tu estilo): sin sonido, sin brillos ni sacudidas y con colores más apagados. La agrupación de varios dispositivos se mantiene.
- La primera vez pide permiso para ver el estado de Concentración.
- `--force-focus` simula No molestar para probarlo.

### Avisos de batería baja
Cada 3 minutos (y al conectar) lee la batería de los dispositivos que la exponen: AirPods y accesorios Bluetooth, y ratones/teclados en receptores Logitech.
- Avisa **una vez al bajar del 10 %** y **otra al bajar del 5 %**; no repite hasta que el dispositivo se carga por encima del 15 %.
- Tarjeta **medio roja** con el anillo marcando lo que queda y el icono sacudiéndose.
- **Sonido propio** (tres notas descendentes generadas por la app); al 5 % suena doble y más urgente.
- En AirPods avisa por cada auricular (el estuche no avisa).
- Los audífonos Logitech G435 por su receptor USB no exponen la batería, así que no pueden avisar (por Bluetooth sí).

## Compilar

Solo necesita las Command Line Tools de Xcode (`xcode-select --install`).

```bash
./build.sh
open build/Conectado.app
```

Para tenerla siempre: copia `build/Conectado.app` a `/Applications` y activa **Abrir al iniciar sesión** en su menú.

## Menú (icono del conector en la barra de menús)

- **Mostrar mis dispositivos**: enseña una tarjeta por cada dispositivo conectado ahora, con su nombre real.
- **Probar animación**: demos de AirPods, teclado, USB, pantalla y desconexión.
- **Estilo**: *Tarjeta* (sube desde abajo, como en el iPhone), *Isla* (se despliega desde el notch) o *Notificación* (entra por arriba a la derecha como un aviso de macOS, con Liquid Glass y el modo claro/oscuro del sistema) o *Dock* (asoma por el extremo del Dock, junto a la papelera, y se expande hacia la derecha; si el Dock está oculto, en un lateral o sin sitio a su derecha, sale como notificación).
- **Avisos de batería baja (10 % y 5 %)**, **Mostrar desconexiones**, **Sonido**, **Abrir al iniciar sesión**.
- En **Probar animación** hay demos de batería baja (10 %), crítica (5 %) y AirPods.

Haz clic en la tarjeta para cerrarla antes de tiempo.

## Notas

- La primera vez macOS pedirá permiso de **Bluetooth**; sin él solo funcionan USB y pantallas.
- Al despertar el Mac se ignoran las reconexiones automáticas durante unos segundos.
- `open build/Conectado.app --args --list` imprime cómo detecta la app lo que tienes conectado.
- `open build/Conectado.app --args --demo-hub --trace` simula enchufar un hub con varios dispositivos (y un rezagado).
- `open build/Conectado.app --args --demo-monitor --trace` simula enchufar un monitor con hub e imprime cuándo sale cada tarjeta.
- `open build/Conectado.app --args --demo-low` muestra los avisos de batería al 10 % y al 5 % con su sonido.
- `Conectado --demo` lanza todas las demos al arrancar; `Conectado --snapshot <carpeta>` renderiza las tarjetas a PNG.
