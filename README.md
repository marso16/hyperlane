<img src="assets/brand/hyperlane-logo-512.png" alt="Hyperlane logo" width="96">

# Hyperlane

Super-fast file transfer over your local network, for **Windows**, **macOS**, **Linux** and **Android**.
No cloud, no account, no internet: files go straight from one device to the other.

<img src="docs/screenshots/desktop-transit.png" alt="Hyperlane on Windows sending a folder to a phone at 83 MB/s" width="100%">

<p>
  <img src="docs/screenshots/android-onramp.png" alt="Pass on Android with files in your hand and two PCs around" width="32%">
  <img src="docs/screenshots/android-incoming.png" alt="Studio PC wants to pass you 4 files: the incoming prompt on Android" width="32%">
  <img src="docs/screenshots/android-transit.png" alt="Receiving on Android at 69 MB/s" width="32%">
</p>

## What it does

- **Fast:** files move over several parallel connections ("lanes"), in large checked chunks, with thousands of small files bundled together. The limit is your network, not the app.
- **Finds devices by itself** on the same Wi-Fi or wired network. Where it cannot (guest Wi-Fi, isolated networks), connect by IP address or by scanning a QR code.
- **Survives dropped connections:** a transfer that loses Wi-Fi picks up where it stopped, without sending again what already arrived.
- **Encrypted:** every transfer is encrypted from one device to the other, so nobody else on the network can read or change your files, or even see their names.
- **Pairs your own devices:** compare a 6-digit code once, and nothing else can pass as them. Paired devices can send to each other without asking.
- **Asks first:** nothing lands on a device until it accepts, unless the sender is a paired device you allowed to send without asking.
- **Checked end to end:** a damaged chunk is noticed and sent again. Files that would not fit are refused up front.
- **Windows:** drag files and folders onto the window, right-click any file or folder in Explorer to **Send with Hyperlane**, and get told (and helped) when Windows Firewall is in the way.
- **macOS and Linux:** drag files and folders onto the window, pick any save folder in Settings, and update from inside the app.
- **Android:** share to Hyperlane from any app, send whole folders, and keep transferring with the screen off.
- **Android TV:** on the TV home screen, and every screen works with the remote's arrows and OK.
- **No app needed on the other side:** open a page for a browser, and any phone or computer on the same network can take files from you or pass you files.
- **Updates itself** from this repository's releases, after checking each download.

Free and open source. If you find it useful, you can [support Hyperlane](#support-hyperlane).

## Download

Get the latest version from the [Releases page](../../releases).

### Android
Most phones from the last few years need `hyperlane-arm64-v8a.apk`. Older 32-bit phones need `hyperlane-armeabi-v7a.apk`. Android asks once to allow installing apps from your browser or file manager.

**Android TV and Google TV:** install the same APK, for example with a file manager app on the TV, or from a computer with `adb install hyperlane-arm64-v8a.apk` (some older TVs need `hyperlane-armeabi-v7a.apk`). Hyperlane then appears on the TV home screen. Many TVs have no file picker, so on those you catch files, and pass only what other apps share to Hyperlane.

### Windows
- **Installer (recommended):** run `hyperlane-windows-x64.msi`. It installs for your user only (no admin prompt) into `%LocalAppData%\Programs\Hyperlane`, adds a Start menu entry, and in *Custom Setup* lets you choose the **desktop shortcut** and the **"Send with Hyperlane"** right-click menu in Explorer (both on by default). Uninstall it from *Settings > Apps > Installed apps*.
- **Portable:** unzip `hyperlane-windows-x64.zip` anywhere and run `hyperlane.exe`.

The installer is not code-signed, so Windows SmartScreen may say "Windows protected your PC": choose **More info > Run anyway**. When Windows Firewall asks, allow Hyperlane on **private networks**, or other devices will not find it. If that prompt was cancelled, or the network is set to Public, Hyperlane says so on its Pass and Catch screens and can fix it with one admin prompt.

### macOS
- Download `hyperlane-macos-universal.dmg` (works on both Apple Silicon and Intel Macs) and drag **Hyperlane** to **Applications**.
- The app is unsigned at first, so macOS Gatekeeper may ask before the first launch: right-click **Hyperlane** in Applications and choose **Open** (or allow it under *System Settings > Privacy & Security*).

### Linux
- **Debian / Ubuntu:** install `hyperlane-linux-x64.deb` with `sudo apt install ./hyperlane-linux-x64.deb`.
- **Portable AppImage:** download `hyperlane-linux-x64.AppImage`, make it executable (`chmod +x hyperlane-linux-x64.AppImage`), and run it.

## Sending files

1. Open Hyperlane on both devices, on the same network.
2. On the sending device, open **Pass** and put files in your hand with **Add files**, **Add a folder** or **Text from clipboard** (**Files**, **Photos**, **Folder** and **Text** on a phone). On desktop you can also drag files and folders onto the window; on Windows, right-click files or folders in Explorer and choose **Send with Hyperlane**; on Android, use **Share > Hyperlane** from any app.
3. Tap the receiving device under **Around you**, or drag your hand onto it. On desktop, files dragged in from outside can be dropped straight onto a device.
4. The other device turns blue and asks whether to **Catch it**. Once it does, both sides show the speed, how far it is, the parallel lanes and every file.

To pass the same files to several devices at once, choose **Pass to several** (or long-press a device) and tick them.

Received files go to `Downloads/Hyperlane` (on Android, the `Download/Hyperlane` folder). On desktop you can pick another folder in **Settings**. Past transfers are listed in **Log**.

### When the other device has no Hyperlane
Open **Catch > Open a page for a browser** (or **Pass > Pass to a browser**) and tap **Open the page**. On the other device, scan the QR code or type the address into its browser. That page can download what is in your hand (one file, or everything as a zip) and pass you files, which you **Catch it** or decline as usual. Each of the two can be switched off. The page stays open until you close it, and only works on your network. It is slower than the app and uses plain HTTP, so close it when you are done.

### When devices do not see each other
Guest Wi-Fi, "AP isolation" and some routers block the way devices find each other. Use **Pass > Type a code or address** and type the address shown under **Catch > Reach this device directly** on the other device. On Android, **Scan its code** reads the QR code shown there instead.

### When the connection drops
The sender keeps trying for about a minute and a half, and follows the other device if it comes back at a new address. After that the transfer waits with **Resume** and **Give up**. Either way it continues where it stopped. Unfinished transfers are kept for three days.

### Pairing your devices
Tap **Pair first** next to a device under **Around you**. Both screens show the same 6-digit code: check that they match and tap **Match** on both. From then on the device is listed as paired, and nothing else on the network can use its name or send as it.

A paired device can send to you without asking: tick **Always catch from ...** in the incoming prompt, or the switch in **Settings > Paired devices**, where you can also unpair it. Devices trusted in Hyperlane 1.0 need pairing once.

### On Android
Transfers keep going with the screen off, with progress in a notification. If files arrive while Hyperlane is in the background, a notification asks you to open it. Closing Hyperlane from the recent apps list stops running transfers.

## Updates

Hyperlane checks this repository for new versions at launch (switchable in **Settings > Updates**), then downloads the new version and checks it against the checksum GitHub publishes before installing. On Android the system asks you to confirm the install. On Windows, macOS and Linux (AppImage or `.deb`), the app closes, applies the update, and opens Hyperlane again.

## Privacy

Hyperlane has no servers and no account. Files and device names only travel between your devices on your local network. The only internet request is the update check against GitHub, which you can turn off. The page for browsers is served by Hyperlane itself, on your network, and only while you keep it open.

### Security

- **Every connection is encrypted.** Offers, file names and control messages go over TLS 1.3. File data is sealed chunk by chunk with ChaCha20-Poly1305 under a fresh key for each transfer, which only the two devices know. A chunk that was changed on the way is refused and sent again.
- **Every device has its own key,** made on first start and kept in the app's folder. Its device id is derived from that key, so a device cannot claim another's id, and an offer is only accepted if it is signed by the device it names.
- **Pairing proves who is who.** Without pairing, transfers are still encrypted, but the first contact with a new device trusts the network to deliver it. Comparing the code when pairing rules out a device in the middle: it would have to guess a one-in-a-million code.
- **The page for browsers is not encrypted.** Browsers cannot use Hyperlane's own encryption, so that page uses plain HTTP. Its address carries a one-time code, so other devices on the network cannot open it by guessing, and every file passed through it still waits for **Catch it**. Close it when you are done.
- **Older versions:** Hyperlane 1.0 had no encryption. It cannot send to or receive from 1.1, and each side tells you to update the other.

## Support Hyperlane

Hyperlane is free, with no ads and no tracking. If it saves you time, a donation helps keep it going. The same addresses are in the app under **Settings > Support Hyperlane**, with QR codes.

| Coin | Network | Address |
|---|---|---|
| USDT | **TRON (TRC20)** | `TV8Hy9fdsjkQt7hE5GnVkDMAWFhMCTVNzo` |
| Bitcoin | **Bitcoin** | `bc1qv7vt2nnn80t484twmcnhx9hsgnw2unny0zsn9t` |

Send each coin only on the network shown: coins sent on another network are lost.

## Build it yourself

Requires Flutter (stable channel).

```bash
flutter pub get
flutter test
dart run tool/bench.dart 1024                 # engine throughput over loopback
flutter build apk --release --split-per-abi   # Android
flutter build windows --release               # Windows (run on Windows)
flutter build linux --release                 # Linux (run on Linux)
flutter build macos --release                 # macOS (run on macOS)
flutter test tool/screenshots_test.dart       # redraw docs/screenshots
```

App icons and installer artwork are generated from `assets/brand/hyperlane-logo.svg` with `tool/make_icons.py` (needs Python with `cairosvg` and `pillow`). Releases are built by GitHub Actions when a `v*` tag is pushed; see [CHANGELOG.md](CHANGELOG.md) for what changed in each version.

## License

[MIT](LICENSE). Bundled fonts (Instrument Sans, JetBrains Mono) are under the SIL Open Font License; see `assets/fonts/`.
