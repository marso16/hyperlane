// Draws the Android TV home-screen banner with the app's own fonts.
//
//   flutter test tool/tv_banner_test.dart
//
// Writes android/app/src/main/res/drawable-xhdpi/tv_banner.png (320x180,
// the size Android TV asks for) and a sharper xxxhdpi copy.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

const _ink = Color(0xFF0E0E10);
const _paper = Color(0xFFF2F1EC);
const _accent = Color(0xFF5B66FF);

Future<void> _loadFont() async {
  final loader = FontLoader('InstrumentSans');
  for (final f in ['Medium', 'Bold']) {
    final bytes = File('assets/fonts/InstrumentSans-$f.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

class _Banner extends StatelessWidget {
  const _Banner();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: _ink,
      padding: const EdgeInsets.fromLTRB(24, 0, 24, 30),
      child: const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          SizedBox(width: 44, height: 5, child: ColoredBox(color: _accent)),
          SizedBox(height: 14),
          Text(
            'hyperlane',
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontFamily: 'InstrumentSans',
              fontSize: 54,
              height: 1,
              fontWeight: FontWeight.w700,
              letterSpacing: -1.2,
              color: _paper,
            ),
          ),
          SizedBox(height: 10),
          Text(
            'Pass files around you',
            textDirection: TextDirection.ltr,
            style: TextStyle(
              fontFamily: 'InstrumentSans',
              fontSize: 15,
              fontWeight: FontWeight.w500,
              color: Color(0xFF9A9AA2),
            ),
          ),
        ],
      ),
    );
  }
}

void main() {
  setUpAll(_loadFont);

  testWidgets('TV banner', (tester) async {
    final key = GlobalKey();
    tester.view.physicalSize = const Size(320, 180);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(RepaintBoundary(key: key, child: const Directionality(textDirection: TextDirection.ltr, child: _Banner())));
    final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(key));
    for (final (dir, ratio) in [('drawable-xhdpi', 1.0), ('drawable-xxxhdpi', 2.0)]) {
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: ratio);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        final file = File('android/app/src/main/res/$dir/tv_banner.png');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(png!.buffer.asUint8List());
      });
    }
  });
}
