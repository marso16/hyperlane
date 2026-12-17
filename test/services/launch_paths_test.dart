import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/crypto/device_key.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/engine/transfer_engine.dart';
import 'package:hyperlane/services/lan_service.dart';
import 'package:hyperlane/services/launch_paths.dart';
import 'package:hyperlane/services/logbook.dart';
import 'package:hyperlane/services/settings_store.dart';
import 'package:hyperlane/services/transfer_hub.dart';
import 'package:path/path.dart' as p;

class _FakeEngine implements EngineLink {
  final _events = StreamController<EngineEvent>.broadcast(sync: true);

  @override
  Stream<EngineEvent> get events => _events.stream;

  @override
  void command(EngineCommand command) {}

  @override
  Future<int> startServer(PeerInfo me, int port, {String? stateDir, DeviceKey? key}) async => port;

  @override
  Future<void> dispose() async => _events.close();
}

void main() {
  group('normalizeLaunchPath', () {
    test('handles regular paths, file URIs, and ignores flags', () {
      expect(normalizeLaunchPath(''), isNull);
      expect(normalizeLaunchPath('   '), isNull);
      expect(normalizeLaunchPath('-psn_0_12345'), isNull);
      expect(normalizeLaunchPath('--help'), isNull);
      expect(normalizeLaunchPath('https://example.com/a'), isNull);

      expect(normalizeLaunchPath('  /tmp/report.pdf  '), '/tmp/report.pdf');
      expect(
        normalizeLaunchPath('file:///home/user/My%20File.txt', windows: false),
        '/home/user/My File.txt',
      );
      expect(
        normalizeLaunchPath('file:///C:/Users/user/photo.jpg', windows: true),
        r'C:\Users\user\photo.jpg',
      );
    });

    test('keeps a dash-prefixed path when that file exists on disk', () async {
      final tmp = await Directory.systemTemp.createTemp('hl_dash');
      addTearDown(() => tmp.delete(recursive: true));
      final oldCwd = Directory.current;
      Directory.current = tmp;
      addTearDown(() => Directory.current = oldCwd);

      await File('-dash.txt').writeAsString('hi');
      expect(normalizeLaunchPath('-dash.txt'), '-dash.txt');
    });
  });

  group('loadPathsOntoRamp', () {
    test('loads files and folders while skipping duplicates and missing entries', () async {
      final tmp = await Directory.systemTemp.createTemp('hl_launch');
      addTearDown(() => tmp.delete(recursive: true));

      final fileA = File(p.join(tmp.path, 'a.txt'))..writeAsStringSync('alpha');
      final dir = Directory(p.join(tmp.path, 'docs'))..createSync();
      File(p.join(dir.path, 'b.txt')).writeAsStringSync('beta');

      final hub = TransferHub(
        lan: LanService(engine: _FakeEngine()),
        settings: SettingsStore(),
        logbook: Logbook(persist: false),
        resolveSaveDir: (chosen) async => (dir: chosen ?? tmp.path, note: null),
        freeSpace: (_) async => null,
      );
      addTearDown(hub.dispose);

      final res = await loadPathsOntoRamp(hub, [
        '-psn_0_999',
        'file://${fileA.path}',
        fileA.path, // duplicate of fileA
        dir.path,
        p.join(tmp.path, 'missing.bin'),
      ]);

      expect(res.offered, 4);
      expect(res.added, 2);
      expect(hub.ramp.map((e) => e.relativePath), ['a.txt', 'docs/b.txt']);
      expect(describeLoadedItems(res.offered, res.added),
          'Added 2 of 4. The rest were already in your hand or could not be read.');
    });

    test('describeLoadedItems matches single, multi, and empty results', () {
      expect(describeLoadedItems(1, 0),
          'Nothing new: already in your hand, empty, or not readable.');
      expect(describeLoadedItems(1, 1), 'In your hand. Pick a device to pass it.');
      expect(describeLoadedItems(3, 3), '3 items in your hand. Pick a device to pass them.');
    });
  });
}
