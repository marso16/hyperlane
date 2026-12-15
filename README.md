<img src="assets/brand/hyperlane-logo-512.png" alt="Hyperlane logo" width="96">

# Hyperlane

Super-fast file transfer over your local network, for **Windows** and **Android**.
No cloud, no account, no internet: files go straight from one device to the other.

<img src="docs/screenshots/desktop-transit.png" alt="Hyperlane on Windows sending a folder to a phone at 83 MB/s" width="100%">

<p>
  <img src="docs/screenshots/android-onramp.png" alt="On-ramp on Android with files loaded and two PCs nearby" width="32%">
  <img src="docs/screenshots/android-incoming.png" alt="The incoming prompt on Android" width="32%">
  <img src="docs/screenshots/android-transit.png" alt="Receiving on Android at 69 MB/s" width="32%">
</p>

## What it does

- **Fast:** files move over several parallel connections ("lanes"), in large checked chunks, with thousands of small files bundled together. The limit is your network, not the app.
- **Finds devices by itself** on the same Wi-Fi or wired network. Where it cannot (guest Wi-Fi, isolated networks), connect by IP address or by scanning a QR code.
- **Survives dropped connections:** a transfer that loses Wi-Fi picks up where it stopped, without sending again what already arrived.
- **Asks first:** nothing lands on a device until it accepts, unless you marked the sender as one of your own trusted devices.
- **Checked end to end:** every chunk carries a checksum and is sent again if it arrives damaged. Files that would not fit are refused up front.
- **Windows:** drag files and folders onto the window, and get told (and helped) when Windows Firewall is in the way.
- **Android:** share to Hyperlane from any app, send whole folders, and keep transferring with the screen off.
- **Updates itself** from this repository's releases, after checking each download.

Free and open source. If you find it useful, you can [support Hyperlane](#support-hyperlane).

## Download

Get the latest version from the [Releases page](../../releases).

### Android
Most phones from the last few years need `hyperlane-arm64-v8a.apk`. Older 32-bit phones need `hyperlane-armeabi-v7a.apk`. Android asks once to allow installing apps from your browser or file manager.

### Windows
- **Installer (recommended):** run `hyperlane-windows-x64.msi`. It installs for your user only (no admin prompt) into `%LocalAppData%\Programs\Hyperlane`, adds a Start menu entry, and in the *Custom Setup* step lets you choose whether to add a **desktop shortcut**. Uninstall it from *Settings > Apps > Installed apps*.
- **Portable:** unzip `hyperlane-windows-x64.zip` anywhere and run `hyperlane.exe`.

The installer is not code-signed, so Windows SmartScreen may say "Windows protected your PC": choose **More info > Run anyway**. When Windows Firewall asks, allow Hyperlane on **private networks**, or other devices will not find it. If that prompt was cancelled, or the network is set to Public, Hyperlane says so on its On-ramp and Exit screens and can fix it with one admin prompt.

## Sending files

1. Open Hyperlane on both devices, on the same network.
2. On the sending device, open **On-ramp** and load files with **Select files**, **Folder**, or **Gallery** on Android. On Windows you can also drag files and folders onto the window; on Android, use **Share > Hyperlane** from any app.
3. Tap the receiving device under **Nearby**.
4. The other device asks whether to accept. Once it does, **In transit** shows the speed, the parallel lanes and every file.

Received files go to `Downloads/Hyperlane` (on Android, the `Download/Hyperlane` folder). On Windows you can pick another folder in **Settings**. Past transfers are listed in **Logbook**.

### When devices do not see each other
Guest Wi-Fi, "AP isolation" and some routers block the way devices find each other. Use **On-ramp > Connect by IP** and type the address shown under **Exit > Direct address** on the other device. On Android, **Scan its code** reads the QR code shown there instead.

### When the connection drops
The sender keeps trying for about a minute and a half, and follows the other device if it comes back at a new address. After that the transfer waits with **Resume** and **Give up**. Either way it continues where it stopped. Unfinished transfers are kept for three days.

### Trusted devices
Turn on **Always accept from ...** in the incoming prompt to skip the prompt for that device from then on. Manage the list in **Settings > Trusted devices**. Only trust your own devices.

### On Android
Transfers keep going with the screen off, with progress in a notification. If files arrive while Hyperlane is in the background, a notification asks you to open it. Closing Hyperlane from the recent apps list stops running transfers.

## Updates

Hyperlane checks this repository for new versions at launch (switchable in **Settings > Updates**), then downloads the new version and checks it against the checksum GitHub publishes before installing. On Android the system asks you to confirm the install. On Windows the app closes, the installer runs, and Hyperlane opens again.

## Privacy

Hyperlane has no servers and no account. Files and device names only travel between your devices on your local network. The only internet request is the update check against GitHub, which you can turn off.

Transfers are not encrypted: use Hyperlane on networks you trust, such as your home network.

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
flutter test tool/screenshots_test.dart       # redraw docs/screenshots
```

App icons and installer artwork are generated from `assets/brand/hyperlane-logo.svg` with `tool/make_icons.py` (needs Python with `cairosvg` and `pillow`). Releases are built by GitHub Actions when a `v*` tag is pushed; see [CHANGELOG.md](CHANGELOG.md) for what changed in each version.

## License

[MIT](LICENSE). Bundled fonts (Barlow, Barlow Condensed, JetBrains Mono) are under the SIL Open Font License; see `assets/fonts/`.
