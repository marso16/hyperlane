# Hyperlane

Super-fast file transfer over your local network, for **Windows** and **Android**.
No cloud, no account, no internet: files go straight from one device to the other.

> Status: early development (milestone M1: transfer engine and in-app updates). Devices cannot send files to each other from the app yet; that arrives in M3. See [plan.md](plan.md) for the roadmap.

## Download

Builds are produced by GitHub Actions:

- **Latest build:** open the [Actions tab](../../actions/workflows/build.yml), pick the latest green run, and download `hyperlane-android` or `hyperlane-windows` under *Artifacts*.
- **Releases:** tagged versions (`v*`) are published on the [Releases page](../../releases).

### Which APK?
Most phones from the last few years need `hyperlane-arm64-v8a.apk`. Older 32-bit phones need `hyperlane-armeabi-v7a.apk`.

### Windows
Unzip `hyperlane-windows-x64.zip` anywhere and run `hyperlane.exe`. When Windows Firewall asks, allow access on **private networks**.

## Updates

From v0.2.0 on, Hyperlane checks GitHub for new versions at launch (switchable in **Settings > Updates**) and can download, verify and install them itself. On Android the system asks you to confirm the install; the first time it also asks you to allow Hyperlane to install apps. On Windows the app closes, updates its folder and reopens.

v0.1.0 has no updater, so install v0.2.0 manually once.

## Build it yourself

Requires Flutter (stable channel).

```bash
flutter pub get
flutter test
dart run tool/bench.dart 1024     # engine throughput over loopback
flutter build apk --release --split-per-abi   # Android
flutter build windows --release               # Windows (run on Windows)
```

## License

[MIT](LICENSE). Bundled fonts (Barlow, Barlow Condensed, JetBrains Mono) are under the SIL Open Font License; see `assets/fonts/`.
