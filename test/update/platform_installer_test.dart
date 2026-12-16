import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/update/platform_installer.dart';

void main() {
  group('LinuxInstaller.detect', () {
    test('returns null on non-x64 Linux', () {
      expect(
        LinuxInstaller.detect(
          abi: Abi.linuxArm64,
          env: {'APPIMAGE': '/home/u/Hyperlane.AppImage'},
          executable: '/tmp/hyperlane',
          hasDpkgMarker: false,
        ),
        isNull,
      );
    });

    test('detects AppImage when APPIMAGE is set', () async {
      final installer = LinuxInstaller.detect(
        abi: Abi.linuxX64,
        env: {'APPIMAGE': '/home/u/Apps/Hyperlane.AppImage'},
        executable: '/tmp/.mount_Hyper/usr/bin/hyperlane',
        hasDpkgMarker: false,
      )!;
      expect(installer.kind, LinuxPackageKind.appImage);
      expect(installer.appImagePath, '/home/u/Apps/Hyperlane.AppImage');
      expect(installer.requiresDigest, isTrue);
      expect(await installer.assetName(), 'hyperlane-linux-x64.AppImage');
    });

    test('detects .deb install when dpkg marker or /opt/hyperlane is used', () async {
      final installer = LinuxInstaller.detect(
        abi: Abi.linuxX64,
        env: const {},
        executable: '/opt/hyperlane/hyperlane',
        hasDpkgMarker: true,
      )!;
      expect(installer.kind, LinuxPackageKind.deb);
      expect(await installer.assetName(), 'hyperlane-linux-x64.deb');
    });

    test('falls back to manual on unpackaged x64 Linux', () async {
      final installer = LinuxInstaller.detect(
        abi: Abi.linuxX64,
        env: const {},
        executable: '/home/u/hyperlane/build/linux/x64/release/bundle/hyperlane',
        hasDpkgMarker: false,
      )!;
      expect(installer.kind, LinuxPackageKind.manual);
      expect(await installer.assetName(), 'hyperlane-linux-x64.AppImage');
    });
  });

  group('MacosInstaller', () {
    test('extracts enclosing .app bundle path', () {
      expect(
        MacosInstaller.appBundleFor('/Applications/Hyperlane.app/Contents/MacOS/Hyperlane'),
        '/Applications/Hyperlane.app',
      );
      expect(
        MacosInstaller.appBundleFor('/Users/u/Applications/Hyperlane.app/Contents/MacOS/Hyperlane'),
        '/Users/u/Applications/Hyperlane.app',
      );
      expect(MacosInstaller.appBundleFor('/usr/local/bin/hyperlane'), isNull);
    });

    test('uses universal dmg asset and requires digest', () async {
      final installer = MacosInstaller(
        executable: '/Applications/Hyperlane.app/Contents/MacOS/Hyperlane',
      );
      expect(installer.requiresDigest, isTrue);
      expect(await installer.assetName(), 'hyperlane-macos-universal.dmg');
    });
  });
}
