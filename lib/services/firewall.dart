import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// What Windows Defender Firewall does to Hyperlane on the network in use.
@immutable
class FirewallStatus {
  const FirewallStatus({
    required this.firewallOn,
    required this.publicNetwork,
    required this.allowed,
    required this.blocked,
  });

  final bool firewallOn;

  /// The network is set to Public in Windows.
  final bool publicNetwork;

  /// An enabled inbound allow rule covers this network.
  final bool allowed;

  /// An enabled inbound block rule covers this network (Windows adds one when
  /// its first "allow access" prompt is cancelled). Blocks win over allows.
  final bool blocked;

  /// Other devices cannot reach this PC.
  bool get closed => firewallOn && (blocked || !allowed);

  static FirewallStatus? fromMap(Object? m) {
    if (m is! Map || m['error'] != null) return null;
    bool flag(String k) => m[k] == true;
    return FirewallStatus(
      firewallOn: flag('firewallOn'),
      publicNetwork: flag('publicNetwork'),
      allowed: flag('allowed'),
      blocked: flag('blocked'),
    );
  }
}

/// Watches whether Windows Firewall lets other devices reach Hyperlane, and
/// offers the fix. Does nothing on other platforms.
class FirewallMonitor extends ChangeNotifier {
  FirewallMonitor({
    MethodChannel? channel,
    bool? enabled,
    this.pollInterval = const Duration(seconds: 2),
  })  : _ch = channel ?? const MethodChannel('dev.hyperlane/windows'),
        enabled = enabled ?? Platform.isWindows;

  final MethodChannel _ch;
  final bool enabled;

  /// How often [fix] looks for the new rule.
  final Duration pollInterval;

  /// Null until checked, or when Windows would not say.
  FirewallStatus? status;

  /// True while waiting for the admin prompt and the new rule.
  bool fixing = false;

  bool get closed => status?.closed ?? false;

  DateTime _lastCheck = DateTime.fromMillisecondsSinceEpoch(0);
  bool _disposed = false;

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  /// Reads the firewall rules. [force] skips the short rate limit used when
  /// the window regains focus.
  Future<void> check({bool force = false}) async {
    if (!enabled) return;
    final now = DateTime.now();
    if (!force && now.difference(_lastCheck) < const Duration(seconds: 5)) return;
    _lastCheck = now;
    try {
      final next = FirewallStatus.fromMap(await _ch.invokeMethod<Object?>('firewallStatus'));
      status = next;
      notifyListeners();
    } catch (_) {
      // Older runner or no firewall service: say nothing rather than guess.
    }
  }

  /// Shows Windows' admin prompt and adds an allow rule, then watches for
  /// the rule to take effect for up to a minute. Returns false if the prompt
  /// was declined or the way is still closed.
  Future<bool> fix({bool includePublic = false}) async {
    if (!enabled || fixing) return false;
    fixing = true;
    notifyListeners();
    try {
      // Returns once the admin prompt is answered.
      final started =
          await _ch.invokeMethod<bool>('fixFirewall', {'includePublic': includePublic}) ?? false;
      if (!started) return false;
      for (var i = 0; i < 30; i++) {
        await check(force: true);
        if (!closed) break;
        await Future<void>.delayed(pollInterval);
      }
      return !closed;
    } catch (_) {
      return false;
    } finally {
      fixing = false;
      notifyListeners();
    }
  }

  /// Opens Windows Settings at the network page, where a network can be
  /// switched from Public to Private.
  Future<void> openNetworkSettings() async {
    try {
      await Process.run('explorer.exe', ['ms-settings:network-status']);
    } catch (_) {}
  }
}
