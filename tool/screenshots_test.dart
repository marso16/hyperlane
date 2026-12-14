// ignore_for_file: invalid_use_of_visible_for_testing_member
// Renders the real app screens with sample data and saves them as PNGs in
// docs/screenshots/, for the README.
//
//   flutter test tool/screenshots_test.dart
//
// Kept out of test/ so CI does not run it.

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import 'package:hyperlane/app.dart';
import 'package:hyperlane/core/protocol.dart';
import 'package:hyperlane/core/sender.dart';
import 'package:hyperlane/engine/transfer_engine.dart';
import 'package:hyperlane/services/device_identity.dart';
import 'package:hyperlane/services/lan_service.dart';
import 'package:hyperlane/services/logbook.dart';
import 'package:hyperlane/services/settings_store.dart';
import 'package:hyperlane/services/transfer_hub.dart';
import 'package:hyperlane/ui/screens/onramp_screen.dart';

import '../test/widget_test.dart' show FakeEngine, device, idleHub;

const _out = 'docs/screenshots';
final _frame = GlobalKey();

Future<void> _loadFonts() async {
  const families = {
    'BarlowCondensed': ['BarlowCondensed-Medium', 'BarlowCondensed-SemiBold', 'BarlowCondensed-Bold'],
    'Barlow': ['Barlow-Regular', 'Barlow-Medium', 'Barlow-SemiBold'],
    'JetBrainsMono': ['JetBrainsMono-Variable'],
  };
  for (final e in families.entries) {
    final loader = FontLoader(e.key);
    for (final f in e.value) {
      final bytes = File('assets/fonts/$f.ttf').readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }
}

void _view(WidgetTester tester, Size logical, double dpr) {
  tester.view.physicalSize = logical * dpr;
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
}

Future<void> _pumpApp(WidgetTester tester, TransferHub hub) async {
  await tester.pumpWidget(
    RepaintBoundary(
      key: _frame,
      child: HyperlaneApp(hub: hub),
    ),
  );
  await tester.pump();
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _shot(WidgetTester tester, String name) async {
  await _settle(tester);
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_frame));
  final dpr = tester.view.devicePixelRatio;
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: dpr);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File(p.join(_out, '$name.png'));
    await file.parent.create(recursive: true);
    await file.writeAsBytes(png!.buffer.asUint8List());
  });
}

/// Brings a transfer to [fraction] done at about [speed] bytes per second.
/// The speed meter measures real time, so this waits a moment between two
/// progress reports.
Future<void> _roll(
  WidgetTester tester,
  FakeEngine engine,
  String id,
  List<int> sizes, {
  required double fraction,
  required double speed,
}) async {
  final total = sizes.fold(0, (s, x) => s + x);
  Future<void> report(int bytes) async {
    final finished = <int>[];
    final partial = <int, int>{};
    var left = bytes;
    for (var i = 0; i < sizes.length; i++) {
      if (left >= sizes[i]) {
        finished.add(i);
        left -= sizes[i];
      } else {
        if (left > 0) partial[i] = left;
        left = 0;
      }
    }
    engine.emit(TransferProgress(id: id, bytes: bytes, finishedFiles: finished, partialFiles: partial));
    await tester.pump();
  }

  engine.emit(TransferRolling(id));
  await tester.pump();
  final start = (total * fraction).round();
  await report(start);
  final clock = Stopwatch()..start();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
  await report(start + (speed * clock.elapsedMicroseconds / 1e6).round());
}

SendItem _item(String rel, int size) => SendItem(path: '/sample/$rel', relativePath: rel, size: size);

void main() {
  setUpAll(_loadFonts);

  testWidgets('desktop', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await _desktop(tester);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('android', (tester) async {
    _view(tester, const Size(412, 915), 2.625);
    OnRampScreen.debugDesktopLayout = false;
    try {
      await _android(tester);
    } finally {
      OnRampScreen.debugDesktopLayout = null;
    }
  });
}

Future<void> _desktop(WidgetTester tester) async {
  _view(tester, const Size(1280, 800), 1.5);
  final engine = FakeEngine();
  final hub = idleHub(engine);
  hub.lan
    ..identity = const DeviceIdentity(id: 'studio', name: 'Studio PC', osCode: 'WIN')
    ..status = LanStatus.online
    ..addresses = [InternetAddress('192.168.1.20')];
  final phone = device('pixel', 'Pixel 8', 'AND', '192.168.1.31');
  hub.lan.devices = [
    phone,
    device('tab', 'Galaxy Tab S9', 'AND', '192.168.1.44'),
    device('laptop', 'Living room laptop', 'WIN', '192.168.1.52'),
  ];
  final items = [
    _item('Holiday 2026/drone-coastline.mp4', 2400000000),
    _item('Holiday 2026/DSC_0412.jpg', 8400000),
    _item('Holiday 2026/DSC_0413.jpg', 7900000),
    _item('Holiday 2026/DSC_0418.jpg', 9100000),
    _item('Holiday 2026/route.gpx', 412000),
    _item('Holiday 2026/notes.txt', 3200),
  ];
  hub.addItems(items);

  await _pumpApp(tester, hub);
  await _shot(tester, 'desktop-onramp');

  await tester.tap(find.text('PIXEL 8'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  final id = engine.commands.whereType<StartSend>().single.id;
  await _roll(tester, engine, id, [for (final i in items) i.size], fraction: 0.38, speed: 92e6);
  await _shot(tester, 'desktop-transit');

  tester.state<NavigatorState>(find.byType(Navigator).first).pop();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text('EXIT').last);
  await _shot(tester, 'desktop-exit');
}

Future<void> _android(WidgetTester tester) async {
  final engine = FakeEngine();
  final hub = TransferHub(
    lan: LanService(engine: engine),
    settings: SettingsStore(),
    logbook: Logbook(persist: false),
    resolveSaveDir: (_) async => (dir: '/storage/emulated/0/Download/Hyperlane', note: null),
    freeSpace: (_) async => null,
  );
  hub.lan
    ..identity = const DeviceIdentity(id: 'pixel', name: 'Pixel 8', osCode: 'AND')
    ..status = LanStatus.online
    ..addresses = [InternetAddress('192.168.1.31')]
    ..devices = [
      device('studio', 'Studio PC', 'WIN', '192.168.1.20'),
      device('laptop', 'Living room laptop', 'WIN', '192.168.1.52'),
    ];
  hub.addItems([
    _item('PXL_20260712_183344.mp4', 612000000),
    _item('PXL_20260712_183901.jpg', 4100000),
    _item('PXL_20260712_184015.jpg', 3800000),
    _item('Boarding pass.pdf', 210000),
  ]);

  await _pumpApp(tester, hub);
  await _shot(tester, 'android-onramp');

  const files = [
    OfferFile(path: 'Mixes/Session 14 - final.wav', size: 486000000),
    OfferFile(path: 'Mixes/Session 14 - stems.zip', size: 1320000000),
    OfferFile(path: 'Mixes/cover.png', size: 2400000),
    OfferFile(path: 'Mixes/notes.md', size: 5100),
  ];
  engine.emit(
    OfferReceived(
      id: 'a1b2c3d4e5f60718293a4b5c6d7e8f90',
      from: const PeerInfo(id: 'studio', name: 'Studio PC', os: 'WIN'),
      files: files,
      address: '192.168.1.20',
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await _shot(tester, 'android-incoming');

  await tester.tap(find.text('ACCEPT'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
  await _roll(
    tester,
    engine,
    'a1b2c3d4e5f60718293a4b5c6d7e8f90',
    [for (final f in files) f.size],
    fraction: 0.57,
    speed: 78e6,
  );
  await _shot(tester, 'android-transit');
}
