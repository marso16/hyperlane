import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hyperlane/app.dart';
import 'package:hyperlane/core/discovery.dart';
import 'package:hyperlane/core/crypto/device_key.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/engine/transfer_engine.dart';
import 'package:hyperlane/services/lan_service.dart';
import 'package:hyperlane/services/logbook.dart';
import 'package:hyperlane/services/settings_store.dart';
import 'package:hyperlane/services/transfer_hub.dart';

/// Records commands and lets the test play engine events.
class FakeEngine implements EngineLink {
  final _events = StreamController<EngineEvent>.broadcast(sync: true);
  final commands = <EngineCommand>[];

  void emit(EngineEvent e) => _events.add(e);

  @override
  Stream<EngineEvent> get events => _events.stream;

  @override
  void command(EngineCommand command) => commands.add(command);

  @override
  Future<int> startServer(PeerInfo me, int port, {String? stateDir, DeviceKey? key}) async => port;

  @override
  Future<void> dispose() async {}
}

/// An idle LAN service (no sockets) wired to [engine], inside a hub.
TransferHub idleHub(FakeEngine engine) => TransferHub(
      lan: LanService(engine: engine),
      settings: SettingsStore(),
      logbook: Logbook(persist: false),
      resolveSaveDir: (chosen) async => (dir: chosen ?? '/tmp/hl-inbox', note: null),
      freeSpace: (_) async => null,
    );

DiscoveredDevice device(String id, String name, String os, String ip, {bool manual = false}) =>
    DiscoveredDevice(
      info: PeerInfo(id: id, name: name, os: os),
      address: InternetAddress(ip),
      port: 53318,
      lastSeen: DateTime.now(),
      manual: manual,
    );

void phone(WidgetTester tester, {double height = 860}) {
  tester.view.physicalSize = Size(400, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('phone layout shows On-ramp and switches tabs', (tester) async {
    phone(tester);
    final hub = idleHub(FakeEngine());
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();

    expect(find.text('SELECT FILES'), findsOneWidget);
    expect(find.text('CONNECT BY IP'), findsOneWidget);

    await tester.tap(find.text('EXIT').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('VISIBLE AS'), findsOneWidget);

    await tester.tap(find.text('SETTINGS').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.text('CONCRETE'), 200, scrollable: find.byType(Scrollable).last);
    await tester.pump();
    await tester.tap(find.text('CONCRETE'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(hub.settings.themeMode, ThemeMode.light);
  });

  testWidgets('desktop layout shows the rail and wordmark', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(HyperlaneApp(hub: idleHub(FakeEngine())));
    await tester.pump();

    expect(find.text('HYPERLANE'), findsOneWidget);
    expect(find.text('LOGBOOK'), findsOneWidget);
  });

  testWidgets('nearby devices appear as plates', (tester) async {
    phone(tester, height: 1200);
    final hub = idleHub(FakeEngine());
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();
    expect(find.text('SCANNING'), findsOneWidget);

    hub.lan
      ..status = LanStatus.online
      ..devices = [
        device('a', 'Office PC', 'WIN', '192.168.1.20'),
        device('b', 'Pixel', 'AND', '192.168.1.31', manual: true),
      ]
      ..notifyListeners();
    await tester.pump();

    expect(find.text('2 FOUND'), findsOneWidget);
    expect(find.text('OFFICE PC'), findsOneWidget);
    expect(find.text('192.168.1.31:53318'), findsOneWidget);
    expect(find.text('IP'), findsOneWidget); // manual tag
  });

  testWidgets('loaded files go to the tapped device and open In transit', (tester) async {
    phone(tester, height: 1400);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    final dir = Directory.systemTemp.createTempSync('hl_ui_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final a = File(p.join(dir.path, 'holiday.jpg'))..writeAsBytesSync(List.filled(2500, 1));
    final b = File(p.join(dir.path, 'notes.txt'))..writeAsBytesSync(List.filled(500, 2));

    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.runAsync(() => hub.addFiles([a.path, b.path, a.path]));
    hub.lan
      ..devices = [device('a', 'Office PC', 'WIN', '192.168.1.20')]
      ..notifyListeners();
    await tester.pump();

    expect(find.text('holiday.jpg'), findsOneWidget);
    expect(find.text('2 FILES · 3.0 KB'), findsOneWidget);

    await tester.tap(find.text('OFFICE PC'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final cmd = engine.commands.whereType<StartSend>().single;
    expect(cmd.host, '192.168.1.20');
    expect(cmd.items.map((i) => i.relativePath), ['holiday.jpg', 'notes.txt']);
    expect(cmd.streams, 4);
    expect(find.text('IN TRANSIT'), findsOneWidget);
    expect(find.text('WAITING FOR OFFICE PC'), findsOneWidget);

    engine.emit(TransferRolling(cmd.id));
    engine.emit(TransferProgress(id: cmd.id, bytes: 2500, finishedFiles: const [0], partialFiles: const {}));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('SENDING'), findsOneWidget);
    expect(find.text('83'), findsOneWidget); // percent

    engine.emit(TransferCompleted(
      id: cmd.id,
      bytes: 3000,
      elapsed: const Duration(seconds: 1),
      savedPaths: const [],
    ));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('DELIVERED'), findsOneWidget);
    expect(find.text('AVERAGE'), findsOneWidget);
    expect(hub.logbook.trips.single.outcome, TripOutcome.done);
  });

  testWidgets('an incoming offer asks first, then shows progress', (tester) async {
    phone(tester, height: 1200);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();

    engine.emit(const OfferReceived(
      id: 'offer1',
      from: PeerInfo(id: 'x', name: 'Pixel', os: 'AND'),
      files: [OfferFile(path: 'DCIM/a.jpg', size: 4000000), OfferFile(path: 'b.mp4', size: 6000000)],
      address: '192.168.1.31',
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('INCOMING'), findsOneWidget);
    expect(find.text('PIXEL'), findsWidgets);
    expect(find.text('a.jpg'), findsOneWidget);

    await tester.tap(find.text('ACCEPT'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final answer = engine.commands.whereType<AnswerOffer>().single;
    expect(answer.id, 'offer1');
    expect(answer.saveDir, '/tmp/hl-inbox');
    expect(find.text('IN TRANSIT'), findsOneWidget);
    expect(find.text('FROM'), findsOneWidget);

    engine.emit(const TransferRolling('offer1'));
    engine.emit(const TransferProgress(id: 'offer1', bytes: 5000000, finishedFiles: [0], partialFiles: {1: 1000000}));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('RECEIVING'), findsOneWidget);
    expect(find.text('50'), findsOneWidget);
    expect(find.text('1 / 2 DONE'), findsOneWidget);

    await tester.tap(find.text('CANCEL TRANSFER'));
    expect(engine.commands.whereType<CancelTransfer>().single.id, 'offer1');
    engine.emit(const TransferStopped('offer1', StopKind.cancelled, 'x'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('CANCELLED'), findsOneWidget);
    expect(find.text('You cancelled the transfer.'), findsOneWidget);
  });

  testWidgets('a withdrawn offer closes its prompt', (tester) async {
    phone(tester);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    engine.emit(const OfferReceived(
      id: 'o2',
      from: PeerInfo(id: 'x', name: 'Pixel', os: 'AND'),
      files: [OfferFile(path: 'a.jpg', size: 10)],
      address: '192.168.1.31',
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('INCOMING'), findsOneWidget);

    engine.emit(const OfferWithdrawn('o2', 'gone'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('INCOMING'), findsNothing);
    expect(find.text('Pixel cancelled before you answered.'), findsOneWidget);
  });

  testWidgets('declining logs the trip and the logbook lists it', (tester) async {
    phone(tester);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    engine.emit(const OfferReceived(
      id: 'o3',
      from: PeerInfo(id: 'x', name: 'Pixel', os: 'AND'),
      files: [OfferFile(path: 'a.jpg', size: 10)],
      address: '192.168.1.31',
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('DECLINE'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(engine.commands.whereType<AnswerOffer>().single.saveDir, isNull);

    await tester.tap(find.text('LOGBOOK').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('FROM PIXEL'), findsOneWidget);
    expect(find.text('DECLINED'), findsOneWidget);
  });

  testWidgets('settings change the lane count', (tester) async {
    phone(tester, height: 1400);
    final hub = idleHub(FakeEngine());
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.tap(find.text('SETTINGS').last);
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey('lanes+')));
    await tester.pump();
    expect(hub.settings.streams, 5);
    for (var i = 0; i < 10; i++) {
      await tester.tap(find.byKey(const ValueKey('lanes-')));
      await tester.pump();
    }
    expect(hub.settings.streams, 1);
  });

  testWidgets('initialPaths loads files onto the On-ramp on launch', (tester) async {
    phone(tester);
    final tmp = Directory.systemTemp.createTempSync('hl_init_paths');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final file = File(p.join(tmp.path, 'launch.txt'))..writeAsStringSync('hello');

    final hub = idleHub(FakeEngine());
    await tester.pumpWidget(HyperlaneApp(hub: hub, initialPaths: [file.path]));
    for (var i = 0; i < 40 && hub.ramp.isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
      await tester.pump();
    }

    expect(hub.ramp.map((e) => e.relativePath), ['launch.txt']);
    expect(find.text('launch.txt'), findsOneWidget);
  });

  test('parseAddress', () {
    expect(parseAddress(' 192.168.1.20 ').$2, Hl.transferPort);
    expect(parseAddress('10.0.0.5:6000').$2, 6000);
    expect(parseAddress('10.0.0.5:6000').$1.address, '10.0.0.5');
    for (final bad in ['', 'pc.local', '300.1.1.1', '1.2.3', '1.2.3.4:0', '1.2.3.4:70000']) {
      expect(() => parseAddress(bad), throwsFormatException, reason: bad);
    }
  });
}
