import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';

/// A Hyperlane device found on the network.
class DiscoveredDevice {
  const DiscoveredDevice({
    required this.info,
    required this.address,
    required this.port,
    required this.lastSeen,
    this.manual = false,
    this.version = Hl.protocolVersion,
  });

  final PeerInfo info;

  /// The protocol it speaks. Older ones are listed so the user knows to
  /// update them, but cannot take files.
  final int version;

  bool get outdated => version < Hl.protocolVersion;

  /// Where its packets came from: the address to connect to.
  final InternetAddress address;

  /// Its transfer (TCP) port.
  final int port;
  final DateTime lastSeen;

  /// Added by hand with "Connect by IP"; never expires.
  final bool manual;

  String get id => info.id;

  DiscoveredDevice copyWith({DateTime? lastSeen, bool? manual}) => DiscoveredDevice(
        info: info,
        address: address,
        port: port,
        lastSeen: lastSeen ?? this.lastSeen,
        manual: manual ?? this.manual,
        version: version,
      );
}

/// Announces this device and listens for others over UDP.
///
/// * Every [interval] it sends a small JSON packet to the multicast group, to
///   255.255.255.255 and to each interface's guessed `/24` broadcast address,
///   from every IPv4 interface, so PCs with VPN or virtual adapters still
///   reach the real LAN.
/// * When it hears a device it has not answered recently, it replies straight
///   to it, so newcomers show up at once instead of after the next round.
/// * Devices not heard from for [expiry] are dropped.
class Discovery {
  Discovery({
    required this.me,
    required this.transferPort,
    this.port = Hl.discoveryPort,
    this.interval = const Duration(seconds: 2),
    this.expiry = const Duration(seconds: 7),
    this.useMulticast = true,
    this.extraTargets = const [],
  });

  /// Who this device says it is. Can change while running (device renamed);
  /// call [announce] afterwards so others see the new name at once.
  PeerInfo me;
  final int transferPort;

  /// UDP port this instance listens on, and the port it announces to.
  final int port;
  final Duration interval;
  final Duration expiry;

  /// Off in tests, where loopback unicast is used instead.
  final bool useMulticast;

  /// Extra unicast destinations (`address`, `port`), used by tests.
  final List<(InternetAddress, int)> extraTargets;

  static final _group = InternetAddress(Hl.discoveryGroup);
  static final _broadcast = InternetAddress('255.255.255.255');

  RawDatagramSocket? _listener;
  final _senders = <RawDatagramSocket>[];
  final _devices = <String, DiscoveredDevice>{};
  final _lastReply = <String, DateTime>{};
  final _manualTargets = <InternetAddress>{};
  final _changes = StreamController<List<DiscoveredDevice>>.broadcast();
  Timer? _announceTimer;
  Timer? _sweepTimer;

  /// Emits the full device list whenever it changes.
  Stream<List<DiscoveredDevice>> get changes => _changes.stream;

  List<DiscoveredDevice> get devices {
    final list = _devices.values.toList()
      ..sort((a, b) => a.info.name.toLowerCase().compareTo(b.info.name.toLowerCase()));
    return list;
  }

  bool get running => _listener != null;

  Future<void> start() async {
    if (running) return;
    final listener = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
      // SO_REUSEPORT does not exist on Windows; elsewhere it lets a second
      // copy of the app (or a test) share the port.
      reusePort: !Platform.isWindows,
    );
    listener.broadcastEnabled = true;
    _listener = listener;

    final interfaces = await _ipv4Interfaces();
    if (useMulticast) {
      var joined = false;
      for (final iface in interfaces) {
        try {
          listener.joinMulticast(_group, iface);
          joined = true;
        } catch (_) {}
      }
      if (!joined) {
        try {
          listener.joinMulticast(_group);
        } catch (_) {
          // Multicast unavailable: broadcasts still work on most networks.
        }
      }
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          try {
            final s = await RawDatagramSocket.bind(addr, 0);
            s
              ..broadcastEnabled = true
              ..multicastHops = 1
              ..listen((_) {}); // drain nothing; senders only send
            _senders.add(s);
          } catch (_) {}
        }
      }
    }

    listener.listen(_onEvent);
    announce();
    _announceTimer = Timer.periodic(interval, (_) => announce());
    _sweepTimer = Timer.periodic(const Duration(seconds: 1), (_) => _sweep());
  }

  Future<void> stop() async {
    _announceTimer?.cancel();
    _sweepTimer?.cancel();
    _listener?.close();
    _listener = null;
    for (final s in _senders) {
      s.close();
    }
    _senders.clear();
  }

  Future<void> dispose() async {
    await stop();
    await _changes.close();
  }

  /// Sends one announcement round now.
  void announce() {
    final packet = _packet(reply: false);
    if (useMulticast) {
      final senders = _senders.isEmpty ? [?_listener] : _senders;
      for (final s in senders) {
        _send(s, packet, _group, port);
        _send(s, packet, _broadcast, port);
        final a = s.address.rawAddress;
        if (a.length == 4 && !s.address.isLoopback && s.address != InternetAddress.anyIPv4) {
          final guess = Uint8List.fromList([a[0], a[1], a[2], 255]);
          _send(s, packet, InternetAddress.fromRawAddress(guess), port);
        }
      }
    }
    final l = _listener;
    if (l == null) return;
    for (final t in _manualTargets) {
      _send(l, packet, t, port);
    }
    for (final (addr, p) in extraTargets) {
      _send(l, packet, addr, p);
    }
  }

  /// Adds a device confirmed by "Connect by IP". It stays until removed, and
  /// it is sent our announcements directly so it can see us too.
  void addManual(PeerInfo info, InternetAddress address, int transferPort) {
    if (info.id == me.id || info.id.isEmpty) return;
    _manualTargets.add(address);
    _devices[info.id] = DiscoveredDevice(
      info: info,
      address: address,
      port: transferPort,
      lastSeen: DateTime.now(),
      manual: true,
    );
    _emit();
    final l = _listener;
    if (l != null) _send(l, _packet(reply: false), address, port);
  }

  void remove(String id) {
    final d = _devices.remove(id);
    if (d != null) {
      _manualTargets.remove(d.address);
      _emit();
    }
  }

  List<int> _packet({required bool reply}) => utf8.encode(jsonEncode({
        'app': 'hyperlane',
        'v': Hl.protocolVersion,
        'id': me.id,
        'name': me.name,
        'os': me.os,
        'port': transferPort,
        'dport': port,
        'reply': reply,
      }));

  void _send(RawDatagramSocket s, List<int> data, InternetAddress to, int toPort) {
    try {
      s.send(data, to, toPort);
    } catch (_) {
      // An interface can disappear (Wi-Fi off); the next round tries again.
    }
  }

  void _onEvent(RawSocketEvent e) {
    if (e != RawSocketEvent.read) return;
    final l = _listener;
    if (l == null) return;
    Datagram? d;
    while ((d = l.receive()) != null) {
      _handle(d!);
    }
  }

  void _handle(Datagram d) {
    if (d.data.length > 2048) return;
    final Object? msg;
    try {
      msg = jsonDecode(utf8.decode(d.data));
    } catch (_) {
      return;
    }
    // Newer versions are listed too: they say for themselves what they need.
    final v = msg is Map ? msg['v'] : null;
    if (msg is! Map || msg['app'] != 'hyperlane' || v is! int || v < 1) return;
    final info = PeerInfo.fromJson(msg);
    if (info.id.isEmpty || info.id == me.id) return;
    final tPort = msg['port'];
    if (tPort is! int || tPort <= 0 || tPort > 65535) return;

    final now = DateTime.now();
    final known = _devices[info.id];
    _devices[info.id] = DiscoveredDevice(
      info: info,
      address: d.address,
      port: tPort,
      lastSeen: now,
      manual: known?.manual ?? false,
      version: v,
    );
    final changed = known == null ||
        known.version != v ||
        known.info.name != info.name ||
        known.address != d.address ||
        known.port != tPort;
    if (changed) _emit();

    // Answer announcements directly, at most once a second per device.
    if (msg['reply'] != true) {
      final last = _lastReply[info.id];
      if (last == null || now.difference(last) > const Duration(seconds: 1)) {
        _lastReply[info.id] = now;
        final dport = msg['dport'];
        final replyPort = dport is int && dport > 0 && dport <= 65535 ? dport : port;
        _send(_listener!, _packet(reply: true), d.address, replyPort);
      }
    }
  }

  void _sweep() {
    final cutoff = DateTime.now().subtract(expiry);
    final before = _devices.length;
    _devices.removeWhere((_, d) => !d.manual && d.lastSeen.isBefore(cutoff));
    if (_devices.length != before) _emit();
  }

  void _emit() {
    if (!_changes.isClosed) _changes.add(devices);
  }

  static Future<List<NetworkInterface>> _ipv4Interfaces() async {
    try {
      return await NetworkInterface.list(type: InternetAddressType.IPv4);
    } catch (_) {
      return const [];
    }
  }
}

/// Private (LAN) IPv4 addresses of this device, for display and QR codes.
Future<List<InternetAddress>> localLanAddresses() async {
  final List<NetworkInterface> ifaces;
  try {
    ifaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
  } catch (_) {
    return const [];
  }
  bool private(InternetAddress a) {
    final b = a.rawAddress;
    return b[0] == 10 ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168);
  }

  final all = [for (final i in ifaces) ...i.addresses.where((a) => !a.isLoopback)];
  final lan = all.where(private).toList();
  return lan.isNotEmpty ? lan : all;
}
