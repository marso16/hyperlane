import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/engine/transfer_engine.dart';
import 'package:hyperlane/services/android_glue.dart';
import 'package:hyperlane/services/logbook.dart';
import 'package:hyperlane/services/transfer_hub.dart';

import '../widget_test.dart' show FakeEngine, device, idleHub;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.hyperlane/android-test');
  late List<MethodCall> calls;
  late FakeEngine engine;
  late TransferHub hub;
  late AndroidGlue glue;

  setUp(() async {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        calls.add(call);
        return switch (call.method) {
          'takeShared' => <Object?>[],
          'openUris' => [
              {'path': '/proc/self/fd/40', 'name': 'clip.mp4', 'size': 5000},
              {'path': '/proc/self/fd/41', 'name': 'photo.jpg', 'size': 300},
            ],
          _ => null,
        };
      },
    );
    engine = FakeEngine();
    hub = idleHub(engine);
    glue = AndroidGlue(hub, channel: channel, enabled: true);
    await glue.start();
  });

  tearDown(() => glue.dispose());

  List<String> methods() => calls.map((c) => c.method).toList();

  test('asks for the notification permission and takes shared files at start', () {
    expect(methods(), containsAll(['requestNotifications', 'takeShared']));
  });

  test('picked files load in place and are released when no longer needed', () async {
    expect(await glue.loadUris(['content://a', 'content://b']), 2);
    expect(hub.ramp.map((i) => i.relativePath), ['clip.mp4', 'photo.jpg']);
    expect(hub.ramp.first.path, '/proc/self/fd/40');
    expect(methods(), isNot(contains('release')));

    // Sending keeps them open even after the ramp is cleared.
    final t = hub.send(device('a', 'Office PC', 'WIN', '192.168.1.20'));
    hub.clearRamp();
    expect(methods(), isNot(contains('release')));

    engine.emit(TransferCompleted(id: t.id, bytes: 5300, elapsed: const Duration(seconds: 1), savedPaths: const []));
    final release = calls.lastWhere((c) => c.method == 'release');
    expect((release.arguments as Map)['paths'], unorderedEquals(['/proc/self/fd/40', '/proc/self/fd/41']));
  });

  test('the service runs exactly while something transfers', () async {
    await glue.loadUris(['content://a']);
    final t = hub.send(device('a', 'Office PC', 'WIN', '192.168.1.20'));
    final start = calls.lastWhere((c) => c.method == 'transferActive');
    expect((start.arguments as Map)['title'], 'Sending to Office PC');
    expect((start.arguments as Map)['progress'], -1);
    expect(methods(), isNot(contains('transferIdle')));

    engine.emit(TransferStopped(t.id, StopKind.failed, 'Network gone.'));
    expect(methods().last, 'notifyFinished');
    expect(methods(), contains('transferIdle'));
    final done = calls.lastWhere((c) => c.method == 'notifyFinished').arguments as Map;
    expect(done['title'], 'Sending to Office PC stopped');
    expect(done['text'], 'Network gone.');
  });

  test('an offer is announced once and cleared when answered', () {
    engine.emit(const OfferReceived(
      id: 'o1',
      from: PeerInfo(id: 'x', name: 'Pixel', os: 'AND'),
      files: [OfferFile(path: 'a.jpg', size: 2000000)],
      address: '192.168.1.31',
    ));
    final note = calls.singleWhere((c) => c.method == 'notifyIncoming').arguments as Map;
    expect(note['title'], 'Pixel wants to send you files');
    expect(note['text'], startsWith('1 file, 2.0 MB.'));

    hub.decline('o1');
    expect(methods(), contains('clearIncoming'));
    expect(methods().where((m) => m == 'notifyIncoming'), hasLength(1));
  });

  test('ongoing text for one and for several transfers', () {
    Transfer make(String id, int total, int bytes) {
      final t = Transfer(
        id: id,
        direction: TripDirection.received,
        peer: const PeerInfo(id: 'x', name: 'Pixel', os: 'AND'),
        files: [OfferFile(path: 'a', size: total)],
        streams: 4,
      )
        ..stage = TransferStage.rolling
        ..bytes = bytes;
      return t;
    }

    final one = ongoingStatus([make('a', 1000, 420)])!;
    expect(one.title, 'Receiving from Pixel');
    expect(one.text, '42%');
    expect(one.progress, 420);

    final two = ongoingStatus([make('a', 1000, 500), make('b', 3000, 500)])!;
    expect(two.title, '2 transfers');
    expect(two.text, '25%');
    expect(two.progress, 250);
    expect(ongoingStatus([]), isNull);
  });

  test('parseOpened skips malformed entries', () {
    final items = AndroidGlue.parseOpened([
      {'path': '/proc/self/fd/9', 'name': 'a.txt', 'size': 3},
      {'path': '/x', 'size': 'big'},
      'junk',
    ]);
    expect(items.single.relativePath, 'a.txt');
  });
}
