<img src="assets/brand/hyperlane-logo-512.png" alt="Hyperlane logo" width="96">

# Hyperlane

Super-fast file transfer over your local network, for **Windows** and **Android**.
No cloud, no account, no internet: files go straight from one device to the other.

> Status: early development (milestone M2: devices find each other on the LAN, Connect by IP, app icon and Windows installer). Sending files from the app arrives in M3. See [plan.md](plan.md) for the roadmap.

## Download

Builds are produced by GitHub Actions:

- **Releases:** tagged versions (`v*`) are built and published on the [Releases page](../../releases).
- **Builds between releases:** pushes to `main` only run the tests. To build the apps from the current `main` without releasing, run `gh workflow run build.yml` (or use *Run workflow* on the [Actions tab](../../actions/workflows/build.yml)), then download `hyperlane-android` or `hyperlane-windows` under *Artifacts* on that run.

### Which APK?
Most phones from the last few years need `hyperlane-arm64-v8a.apk`. Older 32-bit phones need `hyperlane-armeabi-v7a.apk`.

### Windows
- **Installer (recommended):** run `hyperlane-windows-x64.msi`. It installs for your user only (no admin prompt) into `%LocalAppData%\Programs\Hyperlane`, adds a Start menu entry, and in the *Custom Setup* step lets you choose whether to add a **desktop shortcut**. Uninstall it from *Settings > Apps > Installed apps*.
- **Portable:** unzip `hyperlane-windows-x64.zip` anywhere and run `hyperlane.exe`.

The installer is not code-signed yet, so Windows SmartScreen may say "Windows protected your PC": choose **More info > Run anyway**. When Windows Firewall asks, allow Hyperlane on **private networks**, or other devices will not find it.

## Updates

From v0.2.0 on, Hyperlane checks GitHub for new versions at launch (switchable in **Settings > Updates**) and can download, verify and install them itself. On Android the system asks you to confirm the install; the first time it also asks you to allow Hyperlane to install apps. On Windows the app closes, updates its folder and reopens.

v0.1.0 has no updater, so install v0.2.0 manually once.

## Finding other devices

Open Hyperlane on both devices, on the same Wi-Fi or wired network. They appear under **On-ramp > Nearby** within a couple of seconds. If they do not (guest Wi-Fi, "AP isolation", or a firewall blocking it), use **Connect by IP** with the address shown under **Exit > Direct address** on the other device.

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
