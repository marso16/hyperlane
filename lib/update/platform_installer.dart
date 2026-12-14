import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import 'update_checker.dart';

/// Installs a downloaded update on the current platform.
abstract class PlatformInstaller {
  static PlatformInstaller? forThisDevice() {
    if (kIsWeb) return null;
    if (Platform.isAndroid) return AndroidInstaller();
    if (Platform.isWindows) return WindowsInstaller();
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

  /// Hands [file] over to be installed. On Windows this exits the app.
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

  /// Writes a small PowerShell script that waits for this process to exit,
  /// installs the update and starts Hyperlane again. An .msi goes through
  /// Windows Installer; a zip is unpacked over the app folder.
  @override
  Future<void> install(File file) async {
    if (file.path.toLowerCase().endsWith('.msi')) return _installMsi(file);
    return _installZip(file);
  }

  Future<void> _installMsi(File msi) async {
    final script = File(p.join(msi.parent.path, 'hyperlane-apply-msi.ps1'));
    await script.writeAsString(_msiScript);
    await Process.start(
      'powershell.exe',
      [
        '-NoProfile',
        '-ExecutionPolicy', 'Bypass',
        '-WindowStyle', 'Hidden',
        '-File', script.path,
        '-ProcessId', '$pid',
        '-Msi', msi.path,
        '-Exe', Platform.resolvedExecutable,
      ],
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

  /// Runs the new .msi with a progress bar and no questions (/passive).
  /// Windows Installer replaces the old version and keeps the user's
  /// desktop-shortcut choice.
  static const _msiScript = r'''
param([int]$ProcessId, [string]$Msi, [string]$Exe)
$log = Join-Path ([IO.Path]::GetTempPath()) 'hyperlane-update.log'
function Log($m) { Add-Content -LiteralPath $log -Value ("{0}  {1}" -f (Get-Date -Format s), $m) }
try {
  Log "Waiting for Hyperlane ($ProcessId) to exit"
  Wait-Process -Id $ProcessId -Timeout 30 -ErrorAction SilentlyContinue
  $p = Start-Process -FilePath 'msiexec.exe' -ArgumentList @('/i', "`"$Msi`"", '/passive', '/norestart') -Wait -PassThru
  Log ("msiexec finished with code " + $p.ExitCode)
  Remove-Item -LiteralPath $Msi -Force -ErrorAction SilentlyContinue
} catch {
  Log ("Update failed: " + $_)
}
Start-Process -FilePath $Exe
''';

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

/// Helper for UI code: describes a download size.
String describeAsset(ReleaseAsset a) => '${(a.size / 1e6).toStringAsFixed(1)} MB';
