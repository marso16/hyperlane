import 'dart:ffi';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'update_checker.dart';

/// Installs a downloaded update on the current platform.
abstract class PlatformInstaller {
  static PlatformInstaller? forThisDevice() {
    if (kIsWeb || Platform.environment.containsKey('FLUTTER_TEST')) return null;
    if (Platform.isAndroid) return AndroidInstaller();
    if (Platform.isWindows) return WindowsInstaller();
    if (Platform.isLinux) return LinuxInstaller.detect();
    if (Platform.isMacOS) return MacosInstaller();
    return null;
  }

  /// Release asset name for this device, e.g. `hyperlane-arm64-v8a.apk`.
  Future<String> assetName();

  /// Android needs a checksum less (the OS verifies the APK signature).
  bool get requiresDigest;

  /// Null when installing is allowed; otherwise a message for the user.
  Future<String?> blocker();

  /// Lets the user lift the [blocker] (opens a settings screen).
  Future<void> resolveBlocker();

  /// Hands [file] over to be installed. Desktop installers exit the app.
  Future<void> install(File file);
}

class AndroidInstaller extends PlatformInstaller {
  static const _channel = MethodChannel('dev.hyperlane/updater');

  @override
  bool get requiresDigest => false;

  @override
  Future<String> assetName() async {
    final abi = await _channel.invokeMethod<String>('abi') ?? 'arm64-v8a';
    const built = {'arm64-v8a', 'armeabi-v7a', 'x86_64'};
    return 'hyperlane-${built.contains(abi) ? abi : 'arm64-v8a'}.apk';
  }

  @override
  Future<String?> blocker() async {
    final ok = await _channel.invokeMethod<bool>('canInstall') ?? false;
    return ok
        ? null
        : 'Android needs your permission for Hyperlane to install updates. '
            'Turn on "Allow from this source", then come back and tap Install again.';
  }

  @override
  Future<void> resolveBlocker() => _channel.invokeMethod('openInstallSettings');

  @override
  Future<void> install(File file) =>
      _channel.invokeMethod('install', {'path': file.path});
}

class WindowsInstaller extends PlatformInstaller {
  String get _installDir => p.dirname(Platform.resolvedExecutable);

  /// True when running from the folder the per-user .msi installs to. Those
  /// installs update with the next .msi; the portable zip updates in place.
  bool get isMsiInstall {
    final local = Platform.environment['LOCALAPPDATA'];
    if (local == null || local.isEmpty) return false;
    final msiDir = p.join(local, 'Programs', 'Hyperlane');
    return p.equals(p.normalize(_installDir).toLowerCase(), p.normalize(msiDir).toLowerCase());
  }

  @override
  bool get requiresDigest => true;

  @override
  Future<String> assetName() async =>
      isMsiInstall ? 'hyperlane-windows-x64.msi' : 'hyperlane-windows-x64.zip';

  @override
  Future<String?> blocker() async {
    if (kDebugMode) return 'Updates are disabled in debug builds.';
    if (isMsiInstall) return null; // per-user: no admin needed
    final probe = File(p.join(_installDir, '.hyperlane-write-test'));
    try {
      await probe.writeAsString('ok');
      await probe.delete();
      return null;
    } on FileSystemException {
      return 'Hyperlane cannot replace its own files in $_installDir. '
          'Move the Hyperlane folder somewhere you own, such as Documents, and try again.';
    }
  }

  @override
  Future<void> resolveBlocker() async {}

  /// An .msi goes straight to Windows Installer, which also reopens
  /// Hyperlane afterwards. A zip is unpacked over the app folder by a small
  /// PowerShell script that waits for this process to exit.
  @override
  Future<void> install(File file) async {
    if (file.path.toLowerCase().endsWith('.msi')) return _installMsi(file);
    return _installZip(file);
  }

  /// Runs the new .msi with a progress bar and no questions (/passive), then
  /// exits so its files are free. Windows Installer replaces the old version,
  /// keeps the desktop-shortcut choice and, because of HLRELAUNCH=1, opens
  /// Hyperlane again. Its own log goes to %TEMP%\hyperlane-update.log.
  ///
  /// Versions up to 0.5.0 went through a hidden PowerShell script instead,
  /// which Windows security software could stop before it ran.
  Future<void> _installMsi(File msi) async {
    final log = p.join(Directory.systemTemp.path, 'hyperlane-update.log');
    await Process.start(
      'msiexec.exe',
      ['/i', msi.path, '/passive', '/norestart', 'HLRELAUNCH=1', '/l*v', log],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }

  Future<void> _installZip(File zip) async {
    final script = File(p.join(zip.parent.path, 'hyperlane-apply-update.ps1'));
    await script.writeAsString(_script);
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', script.path,
        '-ProcessId', '$pid',
        '-Zip', zip.path,
        '-Dest', _installDir,
        '-Exe', Platform.resolvedExecutable,
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }

  static const _script = r'''
param([int]$ProcessId, [string]$Zip, [string]$Dest, [string]$Exe)
$ErrorActionPreference = 'Stop'
$log = Join-Path ([IO.Path]::GetTempPath()) 'hyperlane-update.log'
function Log($m) { Add-Content -LiteralPath $log -Value ("{0}  {1}" -f (Get-Date -Format s), $m) }
try {
  Log "Waiting for Hyperlane ($ProcessId) to exit"
  Wait-Process -Id $ProcessId -Timeout 30 -ErrorAction SilentlyContinue
  $staging = Join-Path ([IO.Path]::GetTempPath()) ("hyperlane-update-" + [guid]::NewGuid())
  Expand-Archive -LiteralPath $Zip -DestinationPath $staging -Force
  # Files can stay locked for a moment after exit; retry the copy.
  for ($i = 1; $i -le 10; $i++) {
    try {
      Copy-Item -Path (Join-Path $staging '*') -Destination $Dest -Recurse -Force
      break
    } catch {
      if ($i -eq 10) { throw }
      Start-Sleep -Seconds 1
    }
  }
  Remove-Item -LiteralPath $staging -Recurse -Force
  Remove-Item -LiteralPath $Zip -Force
  Log "Update applied to $Dest"
} catch {
  Log ("Update failed: " + $_)
}
Start-Process -FilePath $Exe
''';
}

enum LinuxPackageKind { appImage, deb, manual }

class LinuxInstaller extends PlatformInstaller {
  LinuxInstaller({required this.kind, this.appImagePath, String? executable})
      : _executable = executable ?? Platform.resolvedExecutable;

  final LinuxPackageKind kind;
  final String? appImagePath;
  final String _executable;

  /// Picks the right Linux package kind, or null on unsupported architectures.
  static LinuxInstaller? detect({
    Abi? abi,
    Map<String, String>? env,
    String? executable,
    bool? hasDpkgMarker,
  }) {
    if ((abi ?? Abi.current()) != Abi.linuxX64) return null;
    final environment = env ?? Platform.environment;
    final appImage = environment['APPIMAGE'];
    if (appImage != null && appImage.isNotEmpty) {
      return LinuxInstaller(
        kind: LinuxPackageKind.appImage,
        appImagePath: appImage,
        executable: executable,
      );
    }
    final exe = p.normalize(executable ?? Platform.resolvedExecutable);
    final debInstalled = hasDpkgMarker ??
        (exe == '/opt/hyperlane/hyperlane' ||
            File('/var/lib/dpkg/info/hyperlane.list').existsSync() ||
            File('/var/lib/dpkg/info/hyperlane:amd64.list').existsSync());
    if (debInstalled) {
      return LinuxInstaller(kind: LinuxPackageKind.deb, executable: exe);
    }
    return LinuxInstaller(kind: LinuxPackageKind.manual, executable: exe);
  }

  @override
  bool get requiresDigest => true;

  @override
  Future<String> assetName() async => kind == LinuxPackageKind.deb
      ? 'hyperlane-linux-x64.deb'
      : 'hyperlane-linux-x64.AppImage';

  @override
  Future<String?> blocker() async {
    if (kDebugMode) return 'Updates are disabled in debug builds.';
    switch (kind) {
      case LinuxPackageKind.appImage:
        final target = appImagePath;
        if (target == null || target.isEmpty) {
          return 'Could not locate the running AppImage file.';
        }
        final parent = p.dirname(target);
        if (!await _dirWritable(parent)) {
          return 'Hyperlane cannot replace $target. Move the AppImage somewhere you own and try again.';
        }
        return null;
      case LinuxPackageKind.deb:
        if (!await _hasCommand('pkexec')) {
          return 'Automatic install of .deb updates needs pkexec. Install the update manually with dpkg -i.';
        }
        return null;
      case LinuxPackageKind.manual:
        return 'Automatic install works from the AppImage or .deb package. Download the release from GitHub.';
    }
  }

  @override
  Future<void> resolveBlocker() async {}

  @override
  Future<void> install(File file) async {
    if (kind == LinuxPackageKind.deb) {
      await Process.start(
        'sh',
        [
          '-c',
          'while kill -0 "\$1" 2>/dev/null; do sleep 0.2; done; '
              'if pkexec dpkg -i "\$2"; then rm -f "\$2"; fi; '
              'exec "\$3" >/dev/null 2>&1 &',
          'hyperlane-update',
          '$pid',
          file.path,
          _executable,
        ],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }

    final target = appImagePath!;
    await Process.run('chmod', ['+x', file.path]);
    await Process.start(
      'sh',
      [
        '-c',
        'while kill -0 "\$1" 2>/dev/null; do sleep 0.2; done; '
            'mv -f "\$2" "\$3" && chmod +x "\$3"; '
            'exec "\$3" >/dev/null 2>&1 &',
        'hyperlane-update',
        '$pid',
        file.path,
        target,
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}

class MacosInstaller extends PlatformInstaller {
  MacosInstaller({String? executable})
      : _executable = executable ?? Platform.resolvedExecutable;

  final String _executable;

  /// Returns the enclosing `.app` bundle path when [executable] lives at
  /// `.../<Name>.app/Contents/MacOS/<binary>`, or null otherwise.
  static String? appBundleFor(String executable) {
    final macOsDir = p.dirname(p.normalize(executable));
    if (p.basename(macOsDir) != 'MacOS') return null;
    final contentsDir = p.dirname(macOsDir);
    if (p.basename(contentsDir) != 'Contents') return null;
    final bundleDir = p.dirname(contentsDir);
    return bundleDir.endsWith('.app') ? bundleDir : null;
  }

  @override
  bool get requiresDigest => true;

  @override
  Future<String> assetName() async => 'hyperlane-macos-universal.dmg';

  @override
  Future<String?> blocker() async {
    if (kDebugMode) return 'Updates are disabled in debug builds.';
    final bundle = appBundleFor(_executable);
    if (bundle == null) {
      return 'Hyperlane is not running from an app bundle.';
    }
    final parent = p.dirname(bundle);
    if (parent.startsWith('/Volumes/') || !await _dirWritable(parent)) {
      return 'Move Hyperlane.app to Applications first, then try again.';
    }
    return null;
  }

  @override
  Future<void> resolveBlocker() async {}

  @override
  Future<void> install(File file) async {
    final bundle = appBundleFor(_executable);
    if (bundle == null) {
      throw const UpdateException('Hyperlane is not running from an app bundle.');
    }
    await Process.start(
      'sh',
      [
        '-c',
        'while kill -0 "\$1" 2>/dev/null; do sleep 0.2; done; '
            'mnt=\$(mktemp -d); '
            'if hdiutil attach "\$2" -nobrowse -readonly -quiet -mountpoint "\$mnt"; then '
            '  if [ -d "\$mnt/Hyperlane.app" ]; then '
            '    rm -rf "\$3.old"; '
            '    if mv "\$3" "\$3.old"; then '
            '      if ditto "\$mnt/Hyperlane.app" "\$3"; then '
            '        rm -rf "\$3.old"; '
            '      else '
            '        rm -rf "\$3"; mv "\$3.old" "\$3"; '
            '      fi; '
            '    fi; '
            '  fi; '
            '  hdiutil detach "\$mnt" -quiet || true; '
            'fi; '
            'rmdir "\$mnt" 2>/dev/null || true; '
            'rm -f "\$2"; '
            'open -n "\$3"',
        'hyperlane-update',
        '$pid',
        file.path,
        bundle,
      ],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }
}

Future<bool> _dirWritable(String dir) async {
  final probe = File(p.join(dir, '.hyperlane-write-test'));
  try {
    await probe.writeAsString('ok');
    await probe.delete();
    return true;
  } on FileSystemException {
    return false;
  }
}

Future<bool> _hasCommand(String name) async {
  try {
    final r = await Process.run('which', [name]);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// Helper for UI code: describes a download size.
String describeAsset(ReleaseAsset a) => '${(a.size / 1e6).toStringAsFixed(1)} MB';
