import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../core/connect_code.dart';
import '../core/discovery.dart';
import '../core/ping.dart';
import '../core/protocol.dart';
import '../engine/transfer_engine.dart';
import 'device_identity.dart';
import 'firewall.dart';

enum LanStatus { starting, online, failed }

/// Keeps this device visible on the LAN while the app is open: starts the
/// transfer engine's server (which also answers "Connect by IP" pings) and
/// runs discovery.
class LanService extends ChangeNotifier {
  LanService({EngineLink? engine, FirewallMonitor? firewall})
      : engine = engine ?? TransferEngine(),
        firewall = firewall ?? FirewallMonitor();

  static const _platform = MethodChannel('dev.hyperlane/platform');

  /// Runs every transfer, in a background isolate.
  final EngineLink engine;

  /// Whether Windows Firewall lets other devices in (Windows only).
  final FirewallMonitor firewall;

  LanStatus status = LanStatus.starting;
  String? error;
  DeviceIdentity identity = DeviceIdentity.local();
  List<DiscoveredDevice> devices = const [];
  List<InternetAddress> addresses = const [];
  int port = Hl.transferPort;

  Discovery? _discovery;
  StreamSubscription<List<DiscoveredDevice>>? _sub;
  Timer? _addressTimer;
  bool _disposed = false;

  /// [name] is the name chosen in Settings, if any.
  Future<void> start({String? name}) async {
    identity = await DeviceIdentity.load(chosen: name);
    if (_disposed) return;
    notifyListeners();
    if (Platform.isAndroid) {
      try {
        await _platform.invokeMethod('acquireMulticastLock');
      } catch (_) {}
    }

    try {
      String? stateDir;
      try {
        stateDir = (await getApplicationSupportDirectory()).path;
      } catch (_) {
        // No app folder (tests): receives cannot resume after a drop.
      }
      port = await engine.startServer(
        identity.peer,
        Hl.transferPort,
        stateDir: stateDir,
        key: identity.key,
      );
      final discovery = Discovery(me: identity.peer, transferPort: port);
      _sub = discovery.changes.listen((list) {
        devices = list;
        notifyListeners();
      });
      await discovery.start();
      _discovery = discovery;
      status = LanStatus.online;
      // Opening the port is what makes Windows ask about the firewall; read
      // the outcome now and again whenever the window comes back to front.
      unawaited(firewall.check(force: true));
    } catch (e) {
      status = LanStatus.failed;
      error = 'Could not open the network connection: $e';
    }
    if (_disposed) return;
    await _refreshAddresses();
    // Wi-Fi can change while the app is open.
    _addressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _refreshAddresses());
    notifyListeners();
  }

  /// Applies a new device name (null: back to the platform's name).
  Future<void> rename(String? name) async {
    final fresh = await DeviceIdentity.load(chosen: name, key: identity.key);
    identity = identity.id.isEmpty ? fresh : identity.withName(fresh.name);
    engine.command(SetIdentity(identity.peer));
    final d = _discovery;
    if (d != null) {
      d.me = identity.peer;
      d.announce();
    }
    notifyListeners();
  }

  Future<void> _refreshAddresses() async {
    final next = await localLanAddresses();
    final changed = next.length != addresses.length ||
        Iterable.generate(next.length).any((i) => next[i] != addresses[i]);
    if (changed && !_disposed) {
      addresses = next;
      notifyListeners();
      _discovery?.announce();
    }
  }

  /// "Connect by IP". Accepts `192.168.1.20` or `192.168.1.20:53318`.
  /// Returns the device on success; throws with a readable message otherwise.
  Future<DiscoveredDevice> connectByAddress(String input) async {
    final (address, p) = parseAddress(input);
    final info = await pingPeer(address, port: p, me: identity.peer);
    if (info.id == identity.id) {
      throw const FormatException('That address is this device.');
    }
    _discovery?.addManual(info, address, p);
    return devices.firstWhere(
      (d) => d.id == info.id,
      orElse: () => DiscoveredDevice(
        info: info,
        address: address,
        port: p,
        lastSeen: DateTime.now(),
        manual: true,
      ),
    );
  }

  /// Connects with a scanned QR code: tries each address it lists until one
  /// answers. Throws with the last error if none does.
  Future<DiscoveredDevice> connectByCode(ConnectCode code) async {
    Object error = const FormatException('That code lists no address.');
    for (final a in code.addresses) {
      try {
        return await connectByAddress('$a:${code.port}');
      } on FormatException catch (e) {
        error = e;
        if (e.message == 'That address is this device.') rethrow;
      } catch (e) {
        error = e;
      }
    }
    throw error;
  }

  void forget(String id) => _discovery?.remove(id);

  @override
  void dispose() {
    _disposed = true;
    _addressTimer?.cancel();
    _sub?.cancel();
    _discovery?.dispose();
    engine.dispose();
    firewall.dispose();
    if (Platform.isAndroid) {
      _platform.invokeMethod('releaseMulticastLock').catchError((_) {});
    }
    super.dispose();
  }
}

/// Parses `a.b.c.d` or `a.b.c.d:port`. Throws [FormatException] with a
/// message fit for the user.
(InternetAddress, int) parseAddress(String input) {
  final text = input.trim();
  final m = RegExp(r'^(\d{1,3}(?:\.\d{1,3}){3})(?::(\d{1,5}))?$').firstMatch(text);
  if (m == null) {
    throw const FormatException('Type an address like 192.168.1.20 (port optional).');
  }
  final parts = m[1]!.split('.').map(int.parse).toList();
  if (parts.any((p) => p > 255)) {
    throw const FormatException('Each part of the address must be 0 to 255.');
  }
  final port = m[2] == null ? Hl.transferPort : int.parse(m[2]!);
  if (port < 1 || port > 65535) {
    throw const FormatException('The port must be between 1 and 65535.');
  }
  return (InternetAddress(m[1]!), port);
}
