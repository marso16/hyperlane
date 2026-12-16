import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

enum TripDirection { sent, received }

enum TripOutcome { done, declined, cancelled, failed }

/// One finished transfer, as the Logbook shows it.
@immutable
class Trip {
  const Trip({
    required this.direction,
    required this.outcome,
    required this.peerName,
    required this.peerOs,
    required this.files,
    required this.totalBytes,
    required this.movedBytes,
    required this.elapsed,
    required this.when,
    this.firstFile,
    this.folder,
    this.sourcePaths = const [],
    this.peerId,
  });

  final TripDirection direction;
  final TripOutcome outcome;
  final String peerName;
  final String peerOs;
  final int files;
  final int totalBytes;
  final int movedBytes;
  final Duration elapsed;
  final DateTime when;

  /// Name of the first file, to make the entry recognizable.
  final String? firstFile;

  /// Where received files were saved.
  final String? folder;

  /// Local paths of the files sent (for resend). Only for sent trips.
  final List<String> sourcePaths;

  /// The peer's device id (for pairing check on resend).
  final String? peerId;

  /// Average bytes per second, or 0 if too short to tell.
  double get averageSpeed =>
      elapsed.inMicroseconds <= 0 ? 0 : movedBytes / (elapsed.inMicroseconds / 1e6);

  Map<String, Object?> toJson() => {
        'd': direction.name,
        'o': outcome.name,
        'pn': peerName,
        'po': peerOs,
        'f': files,
        'tb': totalBytes,
        'mb': movedBytes,
        'us': elapsed.inMicroseconds,
        'w': when.millisecondsSinceEpoch,
        if (firstFile != null) 'ff': firstFile,
        if (folder != null) 'dir': folder,
        if (sourcePaths.isNotEmpty) 'sp': sourcePaths,
        if (peerId != null) 'pi': peerId,
      };

  static Trip? fromJson(Object? j) {
    if (j is! Map) return null;
    try {
      return Trip(
        direction: TripDirection.values.byName(j['d'] as String),
        outcome: TripOutcome.values.byName(j['o'] as String),
        peerName: j['pn'] as String,
        peerOs: j['po'] as String,
        files: j['f'] as int,
        totalBytes: j['tb'] as int,
        movedBytes: j['mb'] as int,
        elapsed: Duration(microseconds: j['us'] as int),
        when: DateTime.fromMillisecondsSinceEpoch(j['w'] as int),
        firstFile: j['ff'] as String?,
        folder: j['dir'] as String?,
        sourcePaths: (j['sp'] as List?)?.cast<String>() ?? const [],
        peerId: j['pi'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Transfer history, newest first, kept on the device.
class Logbook extends ChangeNotifier {
  Logbook({this.persist = true});

  static const maxTrips = 300;
  static const _key = 'logbook.v1';

  /// Off in tests.
  final bool persist;

  final List<Trip> _trips = [];
  List<Trip> get trips => List.unmodifiable(_trips);

  Future<void> load() async {
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null) return;
      final list = jsonDecode(raw);
      if (list is! List) return;
      _trips
        ..clear()
        ..addAll(list.map(Trip.fromJson).whereType<Trip>());
      notifyListeners();
    } catch (_) {}
  }

  void add(Trip trip) {
    _trips.insert(0, trip);
    if (_trips.length > maxTrips) _trips.removeRange(maxTrips, _trips.length);
    notifyListeners();
    _save();
  }

  void clear() {
    _trips.clear();
    notifyListeners();
    _save();
  }

  Future<void> _save() async {
    if (!persist) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode([for (final t in _trips) t.toJson()]));
    } catch (_) {}
  }
}
