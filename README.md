# CustomRes

A small, free macOS app for custom resolutions, including Windows-style stretched output on an external monitor.

## Build

Needs macOS 13 or later and the Xcode command line tools (`xcode-select --install`).

```
bash build.sh
open CustomRes.app
```

## Use

CustomRes lives in the menu bar; click the display icon. Pick a preset or type a size, choose a mode, press **Apply**. Press **Stop** (window or menu bar) to restore your screens.

Stretch mode needs an external monitor, the MacBook screen on, and Screen Recording permission.

For **Start at login and apply**, move the app to Applications first.

## Downloading the DMG

Apple Silicon only. The app is not notarized, so macOS blocks it the first time: try to open it, then go to System Settings → Privacy & Security → **Open Anyway**.

## Limits

- Uses Apple's private `CGVirtualDisplay` API, so a macOS update can break it.
- Stretch mode copies each frame, so it adds some delay.
- Rebuilding may require granting Screen Recording permission again.
- Early version, tested on very little hardware.
