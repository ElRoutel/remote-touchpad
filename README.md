# Remote Touchpad

Control mouse and keyboard from the webbrowser of a smartphone
(or any other device with a touchscreen).
To take control open the displayed URL or scan the QR code.

Supports Flatpak's RemoteDesktop portal (for Wayland), X11, macOS and Windows.

## Changes in this fork

* Touchpad gestures with Hyprland: double tap with four fingers opens the
  windows panel, swipe three fingers up or down to toggle fullscreen on the
  active window, swipe four fingers up or down to zoom in or out around the
  cursor (1x, 1.5x, 2x, 3x, 4x).
* Same address on every start: the default port is 47100 and the secret is
  created once and saved in `~/.config/remote-touchpad/secret`, so a page
  added to the home screen keeps working. `-bind` and `-secret` still
  override both.
* Haptic feedback on taps and buttons, also in Safari on iOS, which lacks
  `navigator.vibrate`: the touchpad is covered by the label of a hidden
  `<input type="checkbox" switch>`, so the browser's own click after a one
  finger tap toggles it and the iPhone vibrates. Since iOS 26.5 a click from
  script no longer vibrates, so two and three finger taps and the buttons
  only vibrate on iOS 17.4 to 26.4. Two switches take turns, so quick taps
  don't toggle one that is still moving. Add `?debug` to the address (before
  the `#`) to see how many taps should have vibrated, how many clicks iOS
  sent, and the taps that got none.
* Black screen mode: the ◐ button turns the touchpad fully black with no
  buttons, to feel more like a real trackpad. Hold the top right corner for
  a moment to turn it off. It is remembered on the next visit.
* Easier dragging and selecting: tap, then touch again and move.
  The button stays pressed for a moment after lifting the finger, so the
  finger can be repositioned; a tap ends the drag.
* Stream deck only page: add `?deck` before the `#` in the address (the
  server prints it as "Stream deck only"). That page opens straight on the
  windows and shortcuts panel and stays there after a tap, for a second
  phone used only as a stream deck.
* Press and hold: rest one finger still on the pad for half a second to
  press the left button. Move to drag; it releases like the drag above.
* Panel for Hyprland with two tabs: the open windows (tap to focus one) and
  the SUPER shortcuts from the Hyprland config (tap to run one), read with
  `hyprctl`. Only binds from `hyprctl binds` can be run, the `exit` and
  `submap` binds are left out. The button only appears when running inside
  Hyprland. Works with the classic config and with the Lua config of newer
  Hyprland versions, where `hyprctl dispatch` takes Lua code. Swipe sideways
  to see more windows or shortcuts. The "+" tile opens the workspace after
  the highest numbered one.
* Frosted glass look.

## Installation

* [Flatpak](https://flathub.org/apps/details/com.github.unrud.RemoteTouchpad)
* [Snap](https://snapcraft.io/remote-touchpad)
* [macOS & Windows](https://github.com/Unrud/remote-touchpad/releases/latest)
* Golang:
  * Portal & uinput & X11:

    ```sh
    go install -tags portal,uinput,x11 github.com/unrud/remote-touchpad@latest
    ```
  * Windows:

    ```sh
    go install github.com/unrud/remote-touchpad@latest
    ```

## Screenshots

![screenshot 1](https://raw.githubusercontent.com/Unrud/remote-touchpad/master/screenshots/1.png)

![screenshot 2](https://raw.githubusercontent.com/Unrud/remote-touchpad/master/screenshots/2.png)

![screenshot 3](https://raw.githubusercontent.com/Unrud/remote-touchpad/master/screenshots/3.png)

![screenshot 4](https://raw.githubusercontent.com/Unrud/remote-touchpad/master/screenshots/4.png)
