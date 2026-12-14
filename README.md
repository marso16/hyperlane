<img src="assets/brand/hyperlane-logo-512.png" alt="Hyperlane logo" width="96">

# Hyperlane

Super-fast file transfer over your local network, for **Windows** and **Android**.
No cloud, no account, no internet: files go straight from one device to the other.

> Status: early development (milestone M4: transfers keep running on Android with the screen off, with notifications and Share to Hyperlane). Windows polish arrives in M5. See [plan.md](plan.md) for the roadmap.

## Download

Builds are produced by GitHub Actions:

- **Releases:** tagged versions (`v*`) are built and published on the [Releases page](../../releases).
- **Builds between releases:** pushes to `main` only run the tests. To build the apps from the current `main` without releasing, run `gh workflow run build.yml` (or use *Run workflow* on the [Actions tab](../../actions/workflows/build.yml)), then download `hyperlane-android` or `hyperlane-windows` under *Artifacts* on that run.

### Which APK?
Most phones from the last few years need `hyperlane-arm64-v8a.apk`. Older 32-bit phones need `hyperlane-armeabi-v7a.apk`.

### Windows
- **Installer (recommended):** run `hyperlane-windows-x64.msi`. It installs for your user only (no admin prompt) into `%LocalAppData%\Programs\Hyperlane`, adds a Start menu entry, and in the *Custom Setup* step lets you choose whether to add a **desktop shortcut**. Uninstall it from *Settings > Apps > Installed apps*.
- **Portable:** unzip `hyperlane-windows-x64.zip` anywhere and run `hyperlane.exe`.

The installer is not code-signed yet, so Windows SmartScreen may say "Windows protected your PC": choose **More info > Run anyway**. When Windows Firewall asks, allow Hyperlane on **private networks**, or other devices will not find it. If that prompt was cancelled, or the network is set to Public, Hyperlane says so on its On-ramp and Exit screens and can fix it with one admin prompt.

## Updates

From v0.2.0 on, Hyperlane checks GitHub for new versions at launch (switchable in **Settings > Updates**) and can download, verify and install them itself. On Android the system asks you to confirm the install; the first time it also asks you to allow Hyperlane to install apps. On Windows the app closes, updates its folder and reopens.

v0.1.0 has no updater, so install v0.2.0 manually once.

## Finding other devices

Open Hyperlane on both devices, on the same Wi-Fi or wired network. They appear under **On-ramp > Nearby** within a couple of seconds. If they do not (guest Wi-Fi, "AP isolation", or a firewall blocking it), use **Connect by IP** with the address shown under **Exit > Direct address** on the other device. On Android, **Connect by IP > Scan its code** reads the QR code shown there instead of typing.

## Sending files

1. On the sending device, open **On-ramp** and load files with **Select files** (or **Folder**, or **Gallery** on Android). On Windows you can also drag files and folders onto the window.
2. Tap the receiving device under **Nearby**.
3. The other device asks whether to accept. Once it does, **In transit** shows the speed, the parallel lanes and every file.

Received files go to `Downloads/Hyperlane` (on Android, the `Download/Hyperlane` folder). On Windows you can pick another folder in **Settings**. Past transfers are listed in **Logbook**.

On Android you can also send from any app: **Share > Hyperlane** loads the files on the On-ramp. Transfers keep going with the screen off, with progress in a notification. If an offer arrives while Hyperlane is in the background, a notification asks you to open it. Closing Hyperlane from the recent apps list stops running transfers.

If the connection drops (Wi-Fi hiccup, phone screen off, leaving the room), the sender keeps trying for about a minute and a half and then offers **Resume**. Either way the transfer continues where it stopped, without sending again what already arrived. Files that would not fit are refused up front, with the sizes. Turn on **Always accept from ...** in the incoming prompt to skip the prompt for your own devices; manage them in **Settings > Trusted devices**. On Android, **Folder** sends a whole folder with its subfolders.

## Build it yourself

Requires Flutter (stable channel).

```bash
flutter pub get
flutter test
dart run tool/bench.dart 1024     # engine throughput over loopback
flutter build apk --release --split-per-abi   # Android
flutter build windows --release               # Windows (run on Windows)
```

App icons and installer artwork are generated from `assets/brand/hyperlane-logo.svg` with `tool/make_icons.py` (needs Python with `cairosvg` and `pillow`).

## License

[MIT](LICENSE). Bundled fonts (Barlow, Barlow Condensed, JetBrains Mono) are under the SIL Open Font License; see `assets/fonts/`.
