import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../core/discovery.dart';
import '../core/ping.dart';
import '../core/protocol.dart';
import '../core/receiver.dart';
import 'device_identity.dart';

enum LanStatus { starting, online, failed }

/// Keeps this device visible on the LAN while the app is open: runs the
/// transfer server (which also answers "Connect by IP" pings) and discovery.
///
/// M2 declines incoming transfers; M3 adds the accept dialog and progress.
class LanService extends ChangeNotifier {
  LanService();

  static const _platform = MethodChannel('dev.hyperlane/platform');

  LanStatus status = LanStatus.starting;
  String? error;
  DeviceIdentity identity = DeviceIdentity.local();
  List<DiscoveredDevice> devices = const [];
  List<InternetAddress> addresses = const [];
  int port = Hl.transferPort;

  TransferServer? _server;
  Discovery? _discovery;
  StreamSubscription<List<DiscoveredDevice>>? _sub;
  Timer? _addressTimer;

  Future<void> start() async {
    identity = await DeviceIdentity.load();
    notifyListeners();
    if (Platform.isAndroid) {
      try {
        await _platform.invokeMethod('acquireMulticastLock');
      } catch (_) {}
    }

    try {
      final server = TransferServer(
        me: identity.peer,
        onOffer: (_) async => const ReceiveDecision.decline(),
      );
      try {
        port = await server.start(port: Hl.transferPort);
      } on SocketException {
        // Another app (or a second Hyperlane) holds the usual port: take any
        // free one. Discovery announces the real port, so peers still connect.
        port = await server.start(port: 0);
      }
      _server = server;

      final discovery = Discovery(me: identity.peer, transferPort: port);
      _sub = discovery.changes.listen((list) {
        devices = list;
        notifyListeners();
      });
      await discovery.start();
      _discovery = discovery;
      status = LanStatus.online;
    } catch (e) {
      status = LanStatus.failed;
      error = 'Could not open the network connection: $e';
    }
    await _refreshAddresses();
    // Wi-Fi can change while the app is open.
    _addressTimer = Timer.periodic(const Duration(seconds: 10), (_) => _refreshAddresses());
    notifyListeners();
  }

  Future<void> _refreshAddresses() async {
    final next = await localLanAddresses();
    final changed = next.length != addresses.length ||
        Iterable.generate(next.length).any((i) => next[i] != addresses[i]);
    if (changed) {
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

  void forget(String id) => _discovery?.remove(id);

  @override
  void dispose() {
    _addressTimer?.cancel();
    _sub?.cancel();
    _discovery?.dispose();
    _server?.stop();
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
