import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hyperlane/app.dart';
import 'package:hyperlane/core/discovery.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/engine/transfer_engine.dart';
import 'package:hyperlane/services/lan_service.dart';
import 'package:hyperlane/ui/widgets/plate_toggle.dart';

import 'widget_test.dart' show FakeEngine, device, idleHub, phone;

const pixelId = 'abababababababababababababababab';
const pixel = PeerInfo(id: pixelId, name: 'Pixel', os: 'AND');

void main() {
  testWidgets('PAIR on a nearby device asks it, then shows the code to compare', (tester) async {
    phone(tester, height: 1200);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    hub.lan
      ..status = LanStatus.online
      ..devices = [device(pixelId, 'Pixel', 'AND', '192.168.1.31')]
      ..notifyListeners();
    await tester.pump();

    await tester.tap(find.text('PAIR'));
    await tester.pump();
    final start = engine.commands.whereType<StartPair>().single;
    expect(start.expectId, pixelId);
    expect(start.host, '192.168.1.31');
    expect(find.text('Reaching Pixel...'), findsOneWidget);

    engine.emit(PairCode(id: start.id, peer: pixel, code: '482913', incoming: false));
    await tester.pump();
    expect(find.text('482'), findsOneWidget);
    expect(find.text('913'), findsOneWidget);

    await tester.tap(find.text('MATCH'));
    await tester.pump();
    expect(engine.commands.whereType<AnswerPair>().single.match, isTrue);
    expect(find.text('Waiting for Pixel to answer.'), findsOneWidget);

    engine.emit(PairDone(id: start.id, paired: true, peer: pixel));
    await tester.pump();
    expect(find.text('PAIRED'), findsWidgets);
    expect(hub.settings.isPaired(pixelId), isTrue);
    expect(hub.settings.isTrusted(pixelId), isFalse); // still asks until switched on

    await tester.tap(find.text('DONE'));
    await tester.pump(const Duration(milliseconds: 300));
    // Paired now: a tag instead of the PAIR plate.
    expect(find.text('PAIR'), findsNothing);
  });

  testWidgets('another device asking to pair shows its code; NO MATCH says no', (tester) async {
    phone(tester, height: 1200);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();

    engine.emit(const PairCode(id: 'in1', peer: pixel, code: '070511', incoming: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('070'), findsOneWidget);
    expect(find.textContaining('Pixel wants to pair'), findsOneWidget);

    await tester.tap(find.text('NO MATCH'));
    await tester.pump();
    final answer = engine.commands.whereType<AnswerPair>().single;
    expect(answer.id, 'in1');
    expect(answer.match, isFalse);
    expect(find.textContaining('Nothing was paired'), findsOneWidget);
    engine.emit(const PairDone(id: 'in1', paired: false, peer: pixel));
    await tester.pump();
    expect(hub.settings.isPaired(pixelId), isFalse);
  });

  testWidgets('only paired devices can send without asking', (tester) async {
    phone(tester, height: 1200);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();

    void offer(String id) => engine.emit(OfferReceived(
          id: id,
          from: pixel,
          files: const [OfferFile(path: 'a.jpg', size: 10)],
          address: '192.168.1.31',
        ));

    // Unpaired: asked, with no "always accept", and told how to get it.
    offer('o1');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('INCOMING'), findsOneWidget);
    expect(find.textContaining('Always accept'), findsNothing);
    expect(find.textContaining('pair with it from Nearby'), findsOneWidget);
    await tester.tap(find.text('DECLINE'));
    await tester.pump(const Duration(milliseconds: 300));

    // Paired: asked, and the prompt offers "always accept".
    hub.settings.pair(pixelId, 'Pixel', 'AND');
    offer('o2');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Always accept from Pixel'), findsOneWidget);
    await tester.tap(find.text('DECLINE'));
    await tester.pump(const Duration(milliseconds: 300));

    // Paired with auto-accept: no prompt at all.
    hub.settings.setAutoAccept(pixelId, true);
    offer('o3');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('INCOMING'), findsNothing);
    expect(engine.commands.whereType<AnswerOffer>().where((c) => c.id == 'o3' && c.saveDir != null), hasLength(1));
  });

  testWidgets('a 1.0 device is marked and cannot be sent to or paired', (tester) async {
    phone(tester, height: 1200);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    final old = device(pixelId, 'Old phone', 'AND', '192.168.1.40');
    hub.lan
      ..status = LanStatus.online
      ..devices = [
        DiscoveredDevice(info: old.info, address: old.address, port: old.port, lastSeen: old.lastSeen, version: 1),
      ]
      ..notifyListeners();
    await tester.pump();

    expect(find.text('UPDATE IT'), findsOneWidget);
    expect(find.text('PAIR'), findsNothing);
    await tester.tap(find.text('OLD PHONE'));
    await tester.pump();
    expect(find.textContaining('runs an older Hyperlane'), findsOneWidget);
    expect(engine.commands.whereType<StartSend>(), isEmpty);
  });

  testWidgets('Settings lists paired devices, switches auto-accept and unpairs', (tester) async {
    phone(tester, height: 1400);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    hub.settings.pair(pixelId, 'Pixel', 'AND');
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();
    await tester.tap(find.text('SETTINGS').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.scrollUntilVisible(find.text('UNPAIR'), 200, scrollable: find.byType(Scrollable).last);
    await tester.pump();

    expect(find.text('Pixel'), findsOneWidget);
    expect(find.text('Always ask'), findsOneWidget);
    // Toggle auto-accept; the PlateToggle should change visually.
    await tester.tap(find.byType(PlateToggle).first);
    await tester.pump();
    expect(hub.settings.paired[pixelId]!.autoAccept, isTrue);

    await tester.tap(find.text('UNPAIR'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(hub.settings.isPaired(pixelId), isFalse);
    expect(find.text('None yet'), findsOneWidget);
  });
}
