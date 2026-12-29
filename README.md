# TabScreen: use an Android or Samsung tablet as a second screen for your Mac

**TabScreen extends your Mac's display to a Samsung Galaxy Tab or other Android device, over USB or Wi-Fi.** The tablet becomes a real extra monitor, not a mirror, and nothing needs installing on it: it runs in Chrome.

It is free for personal and other noncommercial use. Think of it as a Sidecar-style second display for people whose tablet isn't an iPad.

<p><img src="docs/connect.png" width="300" alt="TabScreen window on the Mac showing the code to connect an Android tablet over Wi-Fi"> <img src="docs/connected.png" width="300" alt="TabScreen window on the Mac showing a tablet connected by USB cable"></p>

Website: https://mayankmundhra1990.github.io/tabscreen-cast-mac-to-android/

## What it does

- **Extends, doesn't mirror.** macOS sees another Retina display you can arrange, and drag windows onto. It works alongside external monitors.
- **USB or Wi-Fi.** Plug in the cable and the screen opens by itself. Pull it out and the picture carries on over Wi-Fi, then returns to USB when you plug back in.
- **Fast.** Hardware H.264 encoding on the Mac and hardware decoding on the tablet.
- **Touch control.** Tap, double tap, drag, two-finger scroll, and press and hold to right-click. S Pen support is included but not yet tested.
- **Light on the Mac.** About 0.2% of one CPU core on a still screen, and about 5% with the whole screen moving.
- **Private.** The picture goes straight from your Mac to your device. No account, no server, no tracking.

## Measured speed

On a Galaxy Tab S7 FE at 2560 × 1600, with the whole screen moving:

| Connection | Frames per second | Delay |
|---|---|---|
| USB | about 58 | about 62 ms |
| Wi-Fi (5 GHz) | typically 40–52 | mostly 63–80 ms, with spikes of 150–250 ms or more |

## What works with it

| | Status |
|---|---|
| MacBook Air (M4), macOS 26 | Tested |
| Other Apple silicon Macs: MacBook Air, MacBook Pro, Mac mini, iMac, Mac Studio, on macOS 15 or later | Should work, not tested |
| Intel Macs | Not supported by the build |
| Samsung Galaxy Tab S7 FE, Android 14 | Tested |
| Other Samsung Galaxy Tabs and Android tablets | Should work, not tested |
| Android phones: Samsung Galaxy, Google Pixel, OnePlus, Xiaomi and others | Should work, not tested |

The device needs an up-to-date Chrome. If you try another one, please [open an issue](../../issues) and say how it went.

## Install

There is no ready-made download yet; you build it once, which takes about a minute. You need Apple's Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/mayankmundhra1990/tabscreen-cast-mac-to-android.git
cd tabscreen-cast-mac-to-android
./build.sh
open TabScreen.app
```

The build downloads Google's `adb` tool, which USB needs, and creates a private signing certificate on your Mac so that macOS remembers your permissions.

Then, on the Mac:

1. Allow **Screen & System Audio Recording** for TabScreen when asked, and reopen it.
2. For touch control, also allow it under **Accessibility**.

### Connect by USB

1. On the tablet, turn on Developer options (Settings > About > Software information, tap *Build number* seven times), then turn on **USB debugging**.
2. Plug in the cable, and accept **Allow USB debugging?** with *Always allow from this computer* ticked.
3. TabScreen opens in Chrome. Tap once for full screen.

### Connect by Wi-Fi

1. Put both devices on the same network.
2. Scan the code in the TabScreen window and open it in Chrome.
3. The first time, Chrome warns about the certificate, because your Mac made its own. Choose **Advanced**, then **Proceed**.

## Questions

**Can I use a Samsung tablet as a second monitor for a MacBook?**
Yes. That is what TabScreen is for. It adds an extended display, by cable or over Wi-Fi.

**Does Apple Sidecar work with Android or Samsung tablets?**
No, Sidecar only works with iPads. TabScreen offers a similar second screen for Android.

**Can I cast my Mac to an Android phone?**
It should work with phones that have a current Chrome, but only a tablet has been tested.

**Do I need an app on the tablet?**
No, only Chrome.

**Can it mirror the screen instead?**
TabScreen is built to extend the display. It does not have a mirror mode.

**Does it send sound?**
No, only the picture.

**Why does macOS say my screen is being shared?**
macOS shows that whenever an app captures a screen. TabScreen captures only the extra display it creates, and only while a device is connected.

## Security

- The Wi-Fi link is encrypted, and needs the private code shown by your Mac. Anyone with that code on your network can see the extra screen and, if touch is on, control the mouse. Don't share it.
- The USB port is open only to the Mac itself.

## How it works

`CGVirtualDisplay` creates the display, ScreenCaptureKit captures it, VideoToolbox encodes it, and a small built-in server sends it over a WebSocket to a page that decodes it with WebCodecs. USB uses `adb reverse`. `CGVirtualDisplay` is an undocumented part of macOS, so a future macOS update could break it.

The app is plain Swift with no third-party libraries. Everything is in `Sources/`, and the tablet's page is `Resources/index.html`. The scripts in `tests/` measure speed, resource use and link switching on a real device; run `tests/build.sh` first.

## Licence

TabScreen is free for noncommercial use under the [PolyForm Noncommercial License 1.0.0](LICENSE.md).

- **You can** use it for yourself, study it, change it and share it, as long as you pass on the licence and its copyright notice.
- **You can't** use it commercially. That includes selling it, or building a paid product or service from its code.
- Schools, charities and public bodies can use it.

The licence text is what counts; this is only a summary. For commercial use, [open an issue](../../issues) to ask for separate permission.

---

TabScreen is an independent project, not affiliated with or endorsed by Apple, Samsung or Google. Product names belong to their owners.
