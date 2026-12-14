import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:hyperlane/app.dart';

void main() {
  testWidgets('phone layout shows On-ramp and switches tabs', (tester) async {
    tester.view.physicalSize = const Size(400, 860);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(const HyperlaneApp());
    await tester.pump();

    expect(find.text('SELECT FILES'), findsOneWidget);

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

    await tester.pumpWidget(const HyperlaneApp());
    await tester.pump();

    expect(find.text('HYPERLANE'), findsOneWidget);
    expect(find.text('LOGBOOK'), findsOneWidget);
  });
}
