import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'platform_installer.dart';
import 'update_checker.dart';
import 'version.dart';

enum UpdateStage {
  /// Nothing checked yet in this run.
  idle,
  checking,
  upToDate,
  available,
  downloading,

  /// The platform needs the user to allow installs first (Android).
  blocked,

  /// The installer has been handed the file (Android shows its own dialog).
  installing,
  failed,

  /// Not a supported packaged platform (for example Linux ARM64 or tests).
  unsupported,
}

/// State behind the "Check for updates" UI and the update banner.
class UpdateController extends ChangeNotifier {
  UpdateController({UpdateChecker? checker, PlatformInstaller? installer})
      : _checker = checker ?? UpdateChecker(),
        _installer = installer ?? PlatformInstaller.forThisDevice();

  static const _autoCheckKey = 'updates.autoCheck';

  final UpdateChecker _checker;
  final PlatformInstaller? _installer;

  UpdateStage stage = UpdateStage.idle;
  String currentVersion = '';
  AvailableUpdate? update;
  String? message;
  int received = 0;
  int total = 0;
  bool autoCheck = true;
  bool bannerDismissed = false;

  bool get supported => _installer != null;
  bool get showBanner =>
      !bannerDismissed && update != null && stage == UpdateStage.available;

  Future<void> init() async {
    try {
      final info = await PackageInfo.fromPlatform();
      currentVersion = info.version;
    } catch (_) {
      currentVersion = '0.0.0';
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      autoCheck = prefs.getBool(_autoCheckKey) ?? true;
    } catch (_) {}
    if (!supported) stage = UpdateStage.unsupported;
    notifyListeners();
    if (supported && autoCheck) await check(silent: true);
  }

  Future<void> setAutoCheck(bool value) async {
    autoCheck = value;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_autoCheckKey, value);
    } catch (_) {}
  }

  /// Looks for a newer release. With [silent], failures leave no error on
  /// screen (used for the automatic check at launch).
  Future<void> check({bool silent = false}) async {
    final installer = _installer;
    if (installer == null || stage == UpdateStage.checking ||
        stage == UpdateStage.downloading) {
      return;
    }
    _set(UpdateStage.checking);
    try {
      final current = Version.tryParse(currentVersion) ?? const Version(0, 0, 0);
      update = await _checker.check(
        current: current,
        assetName: await installer.assetName(),
      );
      _set(update == null ? UpdateStage.upToDate : UpdateStage.available);
    } catch (e) {
      if (silent) {
        _set(UpdateStage.idle);
      } else {
        _set(UpdateStage.failed, '$e');
      }
    }
  }

  /// Downloads, verifies and installs the available update.
  Future<void> install() async {
    final installer = _installer;
    final u = update;
    if (installer == null || u == null) return;

    final blocker = await installer.blocker();
    if (blocker != null) {
      _set(UpdateStage.blocked, blocker);
      return;
    }

    received = 0;
    total = u.asset.size;
    _set(UpdateStage.downloading);
    try {
      final dir = await getTemporaryDirectory();
      final file = await _checker.download(
        u,
        Directory(p.join(dir.path, 'updates')),
        requireDigest: installer.requiresDigest,
        onProgress: (r, t) {
          received = r;
          total = t;
          notifyListeners();
        },
      );
      _set(UpdateStage.installing);
      await installer.install(file);
    } catch (e) {
      _set(UpdateStage.failed, '$e');
    }
  }

  /// Opens the system screen that lifts the install blocker (Android).
  Future<void> resolveBlocker() async {
    await _installer?.resolveBlocker();
    _set(UpdateStage.available);
  }

  void dismissBanner() {
    bannerDismissed = true;
    notifyListeners();
  }

  void _set(UpdateStage s, [String? msg]) {
    stage = s;
    message = msg;
    notifyListeners();
  }

  @override
  void dispose() {
    _checker.close();
    super.dispose();
  }
}
