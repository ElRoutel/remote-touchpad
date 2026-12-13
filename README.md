# Remote Touchpad

Control mouse and keyboard from the webbrowser of a smartphone
(or any other device with a touchscreen).
To take control open the displayed URL or scan the QR code.

Supports Flatpak's RemoteDesktop portal (for Wayland), X11, macOS and Windows.

## Changes in this fork

* Same address on every start: the default port is 47100 and the secret is
  created once and saved in `~/.config/remote-touchpad/secret`, so a page
  added to the home screen keeps working. `-bind` and `-secret` still
  override both.
* Haptic feedback on taps and buttons, also in Safari on iOS 18+
  (using the `<input type="checkbox" switch>` trick, since Safari lacks
  `navigator.vibrate`).
* Easier dragging and selecting: tap, then touch again and move.
  The button stays pressed for a moment after lifting the finger, so the
  finger can be repositioned; a tap ends the drag.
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
