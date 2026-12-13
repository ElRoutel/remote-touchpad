# Remote Touchpad para iPhone (app nativa)

App de SwiftUI que habla con el mismo servidor que la página web (`remote-touchpad`
en la PC, puerto 47100). No necesita cambios en el servidor.

Lo que trae:

- Vibración con Core Haptics, con fuerza, tipo de golpe y refuerzo ajustables.
  Cada evento se siente distinto: clic (un golpe), clic derecho (dos), clic
  central (tres), clic sostenido (zumbido más largo), soltar (golpe ligero).
- Lectura de cada muestra del dedo (hasta 120 por segundo en pantallas ProMotion)
  con posición precisa de UIKit.
- Los mismos gestos de la web: toque, toque y arrastrar, dedo quieto para
  sostener el clic, 2 dedos para scroll y clic derecho, 3 dedos para clic
  central, y con Hyprland: 3 dedos arriba o abajo para pantalla completa, 4 dedos
  para zoom y doble toque con 4 dedos para el panel de ventanas.
- Panel de ventanas y atajos de Hyprland, con botón de escritorio nuevo.
- Teclas multimedia, flechas, teclado numérico y envío de texto.
- Pantalla negra que baja el brillo; se sale manteniendo la esquina superior derecha.
- Escáner de QR para la dirección que imprime el servidor; la clave se guarda en el llavero.

## Cómo se compila

El flujo `.github/workflows/ios.yaml` corre en una Mac de GitHub Actions
(gratis en repos públicos):

1. `swift test` en `ios/TouchpadCore` (la lógica de gestos, el envío y la clave).
2. `xcodegen generate` crea el proyecto de Xcode a partir de `project.yml`.
3. `xcodebuild` compila sin firmar y el `.ipa` queda como artefacto
   `RemoteTouchpad-ipa` en la página de la ejecución.

Para correrlo a mano: pestaña Actions del repo, "iOS app", "Run workflow".

## Cómo se instala

La forma más directa desde Arch es iloader (https://github.com/nab138/iloader),
que también instala SideStore:

1. Instala `usbmuxd` y iloader (AUR o la página de releases de iloader).
2. Conecta el iPhone por USB, abre iloader e inicia sesión con tu Apple ID.
3. Si aún no tienes SideStore, instálalo desde iloader (deja el archivo de
   emparejamiento listo). En el iPhone instala LocalDevVPN desde la App Store.
4. Descarga el artefacto `RemoteTouchpad-ipa` de la ejecución de Actions y
   descomprímelo: adentro está `RemoteTouchpad.ipa`.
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
