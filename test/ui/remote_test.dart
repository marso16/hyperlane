import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hyperlane/app.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/engine/transfer_engine.dart';
import 'package:hyperlane/ui/widgets/pressable.dart';

import '../widget_test.dart' show FakeEngine, idleHub, phone;

/// A TV remote sends arrow keys and "select" (its OK button); a keyboard
/// sends Tab, arrows and Enter. Every control must work with them.
void main() {
  testWidgets('an offer can be caught with the remote: Catch it has the focus', (tester) async {
    phone(tester, height: 1200);
    final engine = FakeEngine();
    final hub = idleHub(engine);
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();

    engine.emit(const OfferReceived(
      id: 'o1',
      from: PeerInfo(id: 'x', name: 'Pixel', os: 'AND'),
      files: [OfferFile(path: 'a.jpg', size: 1000)],
      address: '192.168.1.31',
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1000));
    expect(find.textContaining('wants to pass you'), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(engine.commands.whereType<AnswerOffer>().single.saveDir, isNotNull);
  });

  testWidgets('Tab reaches the Catch tab and Enter opens it', (tester) async {
    phone(tester);
    final hub = idleHub(FakeEngine());
    await tester.pumpWidget(HyperlaneApp(hub: hub));
    await tester.pump();
    expect(find.text('Around you'), findsOneWidget);

    // Tab into the app until the Catch tab has the focus, then press it.
    final catchTab = find.ancestor(of: find.text('Catch'), matching: find.byType(Pressable)).first;
    for (var i = 0; i < 30; i++) {
      final focus = Focus.of(tester.element(find.descendant(of: catchTab, matching: find.byType(CustomPaint)).first));
      if (focus.hasPrimaryFocus) break;
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.text('Others see you as'), findsOneWidget);
  });
}
