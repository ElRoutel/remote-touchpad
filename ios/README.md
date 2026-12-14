# Remote Touchpad para iPhone (app nativa)

App de SwiftUI que habla con el mismo servidor que la página web (`remote-touchpad`
en la PC, puerto 47100). Todo funciona con el servidor de siempre, menos cambiar
de escritorio con 3 o 4 dedos a los lados: eso usa un comando nuevo (`W+`/`W-`)
que está en el servidor de esta rama (ver "Actualizar").

Lo que trae:

- Vibración con Core Haptics, con fuerza, tipo de golpe y refuerzo ajustables.
  Cada evento se siente distinto: clic (un golpe), clic derecho (dos), clic
  central (tres), clic sostenido (zumbido más largo), soltar (golpe ligero).
- Lectura de cada muestra del dedo (hasta 120 por segundo en pantallas ProMotion)
  con posición precisa de UIKit.
- Los mismos gestos de la web: toque, toque y arrastrar, dedo quieto para
  sostener el clic, 2 dedos para scroll y clic derecho, 3 dedos para clic
  central, y con Hyprland: 3 dedos arriba o abajo para pantalla completa, 4 dedos
  arriba o abajo para zoom y doble toque con 4 dedos para el panel de ventanas.
- Sensación de trackpad de Mac, hecha por software:
  - Aceleración como la de macOS: una curva suave sobre la velocidad del dedo
    (no por eje, así las diagonales no se tuercen). Lento es preciso, rápido
    cruza la pantalla. Ajustable en Ajustes > Como en la Mac (0 = lineal).
  - Scroll con inercia: el scroll de 2 dedos sigue y frena al soltar
    (el mismo frenado que el scroll de iOS) y se detiene al volver a tocar.
  - Rechazo de palma: se ignora lo que toque más grande que un dedo, un dedo
    quieto en la orilla hasta que se mueva, y los toques de menos de 20 ms.
    En Ajustes se ve el tamaño de tu último dedo para calibrar.
  - Con Hyprland: 3 o 4 dedos a los lados cambian de escritorio (el siguiente o
    el anterior que esté abierto en ese monitor), como los Spaces de la Mac.
- Panel de ventanas y atajos de Hyprland, con botón de escritorio nuevo.
- Teclas multimedia, flechas, teclado numérico y envío de texto.
- Pantalla negra que baja el brillo; se sale manteniendo la esquina superior derecha.
- Escáner de QR para la dirección que imprime el servidor; la clave se guarda en el llavero.

## Actualizar (si ya la tienes instalada)

1. Trae los cambios y corre las pruebas de la lógica:

   ```bash
   cd remote-touchpad && git checkout ios-app && git pull
   cd ios/TouchpadCore && swift test
   ```

2. Compila el `.ipa` y reinstálalo con iloader (Import IPA), como la primera vez:

   ```bash
   cd .. && xtool dev build --ipa -c release   # queda en ios/xtool/RemoteTouchpad.ipa
   ```

   Los ajustes guardados se conservan; las opciones nuevas empiezan encendidas.

3. Para cambiar de escritorio con 3 o 4 dedos a los lados, recompila el
   servidor desde esta misma rama y reinícialo:

   ```bash
   cd .. && go build -tags portal,uinput,x11 -o ~/go/bin/remote-touchpad .
   ```

   Con el servidor viejo, ese gesto solo muestra un aviso de actualizar el
   servidor; lo demás sigue igual.

## Compilar e instalar desde Arch con xtool

[xtool](https://github.com/xtool-org/xtool) compila y firma apps de iOS en Linux
con un Apple ID gratis, sin Mac. Usa `Package.swift` y `xtool.yml` de esta carpeta.

1. Paquetes del sistema y Swift (6.3 o más nuevo):

   ```bash
   sudo pacman -S --needed git usbmuxd libimobiledevice fuse2
   yay -S swift-bin          # o: paru -S swift-bin
   swift --version
   ```

2. xtool (AppImage):

   ```bash
   curl -fL "https://github.com/xtool-org/xtool/releases/latest/download/xtool-$(uname -m).AppImage" -o xtool
   chmod +x xtool
   sudo mv xtool /usr/local/bin/
   xtool --help
   ```

3. Descarga `Xcode.xip` (Xcode 26) desde https://developer.apple.com/download/all/
   en el navegador. Apple pide iniciar sesión con tu Apple ID y aceptar sus
   términos; con una cuenta gratis basta. Pesa varios GB, y la extracción
   necesita bastante espacio libre.

4. Configura la cuenta y el SDK de iOS (una sola vez):

   ```bash
   xtool setup
   ```

   Elige `1: Password` (cuenta gratis), escribe tu Apple ID, contraseña y el
   código de doble factor, y luego la ruta al `Xcode.xip`. Para revisar:
   `swift sdk list` debe mostrar el SDK de Darwin.

5. Empareja el iPhone: conéctalo por USB, desbloquéalo y corre
   `idevicepair pair`; toca "Confiar" en el iPhone. `idevice_id -l` debe mostrar
   su identificador. Activa el Modo de desarrollador en
   Ajustes > Privacidad y seguridad (iOS pide reiniciar).

6. Pruebas de la lógica (corren en Linux, sin iPhone):

   ```bash
   git clone -b ios-app https://github.com/ElRoutel/remote-touchpad
   cd remote-touchpad/ios/TouchpadCore
   swift test
   ```

7. Compila, firma e instala en el iPhone conectado:

   ```bash
   cd ..            # carpeta ios
   xtool dev run -c release
   ```

   La primera vez tarda. Si falla al instalar, acepta el aviso en el iPhone y
   repítelo. Luego en Ajustes > General > VPN y gestión de dispositivos, confía
   en tu Apple ID y abre la app.

   Para sacar solo el `.ipa` sin firmar (por ejemplo, para instalarlo con
   iloader o SideStore): `xtool dev build --ipa -c release`; queda en la carpeta
   `xtool/`. Para esto no hace falta iniciar sesión en xtool: basta con instalar
   el SDK con `xtool sdk install /ruta/a/Xcode.xip` en lugar de `xtool setup`.

Si tu Apple ID tiene llaves de seguridad, Apple no da el código de 6 dígitos
que piden xtool, SideStore e iloader. Usa un segundo Apple ID gratis, sin
llaves de seguridad y con un número de teléfono para recibir el código por SMS,
solo para firmar apps.

Con un Apple ID gratis la firma dura 7 días: vuelve a correr
`xtool dev run -c release` antes de que venza. Caben 3 apps firmadas a la vez.

## Compilar en una Mac o en GitHub Actions

El flujo `.github/workflows/ios.yaml` corre en una Mac de GitHub Actions
(gratis en repos públicos, si la cuenta no tiene bloqueos de facturación):

1. `swift test` en `ios/TouchpadCore` (la lógica de gestos, el envío y la clave).
2. `xcodegen generate` crea el proyecto de Xcode a partir de `project.yml`.
3. `xcodebuild` compila sin firmar y el `.ipa` queda como artefacto
   `RemoteTouchpad-ipa` en la página de la ejecución.

## Instalar un .ipa ya compilado

Si ya tienes el `.ipa` (de Actions o de `xtool dev build --ipa`), otra forma es iloader (https://github.com/nab138/iloader),
que también instala SideStore:

1. Instala `usbmuxd` y iloader (AUR o la página de releases de iloader).
2. Conecta el iPhone por USB, abre iloader e inicia sesión con tu Apple ID.
3. Si aún no tienes SideStore, instálalo desde iloader (deja el archivo de
   emparejamiento listo). En el iPhone instala LocalDevVPN desde la App Store.
4. Ten a mano `RemoteTouchpad.ipa` (de `xtool/` o del artefacto de Actions,
   descomprimido).
5. Instálalo con "Import IPA" en iloader, o en el iPhone: pasa el `.ipa` a
   Archivos, abre SideStore, enciende LocalDevVPN, ve a "My Apps" y toca "+".
6. La primera vez, en Ajustes > General > VPN y gestión de dispositivos, confía
   en tu Apple ID. En iOS 16 o más nuevo también activa el Modo de desarrollador.

Con un Apple ID gratis la firma dura 7 días y caben 3 apps activas a la vez
(SideStore cuenta como una). Para renovarla, abre SideStore con LocalDevVPN
encendido y toca "Refresh All" antes de que pasen los 7 días.

Al abrir la app, escanea el QR que imprime `remote-touchpad` o pega la
dirección (`http://IP:47100/#clave`). iOS pedirá permiso de red local la
primera vez: acéptalo o no podrá llegar a la PC.
