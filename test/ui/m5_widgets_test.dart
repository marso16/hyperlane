import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hyperlane/services/firewall.dart';
import 'package:hyperlane/ui/theme/palette.dart';
import 'package:hyperlane/ui/theme/theme.dart';
import 'package:hyperlane/ui/screens/exit_screen.dart';
import 'package:hyperlane/ui/widgets/firewall_notice.dart';
import 'package:hyperlane/ui/widgets/qr_plate.dart';

import '../widget_test.dart' show FakeEngine, idleHub;

Widget themed(Widget child) => MaterialApp(
      theme: buildTheme(HlPalette.dark, Brightness.dark),
      home: Scaffold(body: SingleChildScrollView(child: child)),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/firewall-ui');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  Future<FirewallMonitor> monitorWith(Map<String, Object> status) async {
    messenger.setMockMethodCallHandler(channel, (_) async => status);
    final m = FirewallMonitor(channel: channel, enabled: true);
    await m.check(force: true);
    return m;
  }

  testWidgets('firewall notice stays hidden while the way is open', (tester) async {
    final m = await monitorWith({'firewallOn': true, 'allowed': true});
    await tester.pumpWidget(themed(FirewallNotice(firewall: m)));
    expect(find.textContaining('FIREWALL'), findsNothing);
    expect(find.textContaining('PUBLIC'), findsNothing);
  });

  testWidgets('a block rule offers to allow Hyperlane', (tester) async {
    final m = await monitorWith({'firewallOn': true, 'allowed': true, 'blocked': true});
    await tester.pumpWidget(themed(FirewallNotice(firewall: m)));
    expect(find.text('WINDOWS FIREWALL BLOCKS HYPERLANE'), findsOneWidget);
    expect(find.text('ALLOW HYPERLANE'), findsOneWidget);
  });

  testWidgets('a public network offers settings or allowing anyway', (tester) async {
    final m = await monitorWith({'firewallOn': true, 'publicNetwork': true});
    await tester.pumpWidget(themed(FirewallNotice(firewall: m)));
    expect(find.text('THIS NETWORK IS SET TO PUBLIC'), findsOneWidget);
    expect(find.text('NETWORK SETTINGS'), findsOneWidget);
    expect(find.text('ALLOW ANYWAY'), findsOneWidget);
  });

  testWidgets('Exit shows a connect code when there is an address', (tester) async {
    tester.view.physicalSize = const Size(420, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final hub = idleHub(FakeEngine());
    Widget exit() => MaterialApp(
          theme: buildTheme(HlPalette.dark, Brightness.dark),
          home: Scaffold(body: ExitScreen(lan: hub.lan, hub: hub)),
        );
    await tester.pumpWidget(exit());
    expect(find.byType(QrPlate), findsNothing);

    hub.lan.addresses = [InternetAddress('192.168.1.20')];
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(exit());
    final qr = tester.widget<QrPlate>(find.byType(QrPlate));
    expect(qr.data, contains('192.168.1.20'));
  });
}
