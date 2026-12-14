import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hyperlane/app.dart';
import 'package:hyperlane/core/discovery.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/services/lan_service.dart';

/// The real service opens sockets; widget tests use an idle one whose fields
/// are set by hand.
LanService idleLan() => LanService();

void main() {
  testWidgets('phone layout shows On-ramp and switches tabs', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(HyperlaneApp(lan: idleLan()));
    await tester.pump();

    expect(find.text('SELECT FILES'), findsOneWidget);
    expect(find.text('CONNECT BY IP'), findsOneWidget);

    await tester.tap(find.text('EXIT').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('VISIBLE AS'), findsOneWidget);

    await tester.tap(find.text('SETTINGS').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('CONCRETE'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('CONCRETE'), findsOneWidget);
  });

  testWidgets('desktop layout shows the rail and wordmark', (tester) async {
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(HyperlaneApp(lan: idleLan()));
    await tester.pump();

    expect(find.text('HYPERLANE'), findsOneWidget);
    expect(find.text('LOGBOOK'), findsOneWidget);
  });

  testWidgets('nearby devices appear as plates', (tester) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final lan = idleLan();
    await tester.pumpWidget(HyperlaneApp(lan: lan));
    await tester.pump();
    expect(find.text('SCANNING'), findsOneWidget);

    lan
      ..status = LanStatus.online
      ..devices = [
        DiscoveredDevice(
          info: const PeerInfo(id: 'a', name: 'Office PC', os: 'WIN'),
          address: InternetAddress('192.168.1.20'),
          port: 53318,
          lastSeen: DateTime.now(),
        ),
        DiscoveredDevice(
          info: const PeerInfo(id: 'b', name: 'Pixel', os: 'AND'),
          address: InternetAddress('192.168.1.31'),
          port: 53318,
          lastSeen: DateTime.now(),
          manual: true,
        ),
      ]
      ..notifyListeners();
    await tester.pump();

    expect(find.text('2 FOUND'), findsOneWidget);
    expect(find.text('OFFICE PC'), findsOneWidget);
    expect(find.text('192.168.1.31:53318'), findsOneWidget);
    expect(find.text('IP'), findsOneWidget); // manual tag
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
