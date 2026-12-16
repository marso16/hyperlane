import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/services/hotspot_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('dev.hyperlane/hotspot');
  late List<MethodCall> calls;
  late HotspotService service;

  setUp(() {
    calls = [];
    service = HotspotService();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async {
        calls.add(call);
        return switch (call.method) {
          'isAvailable' => true,
          'startHotspot' => <String, dynamic>{
            'ssid': 'Hyperlane-ABCD',
            'password': 'hunter2',
          },
          _ => null,
        };
      },
    );
  });

  tearDown(() async {
    try {
      await service.stop();
    } catch (_) {}
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => null);
  });

  List<String> methods() => calls.map((c) => c.method).toList();

  test('asks whether a hotspot is available', () async {
    expect(await service.isAvailable, isTrue);
    expect(methods(), contains('isAvailable'));
  });

  test('start returns ssid and password', () async {
    final info = await service.start();
    expect(info.ssid, 'Hyperlane-ABCD');
    expect(info.password, 'hunter2');
    expect(methods(), contains('startHotspot'));
  });

  test('start throws when no ssid comes back', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (call) async => <String, dynamic>{'ssid': '', 'password': 'x'},
    );
    expect(() => service.start(), throwsA(isA<HotspotError>()));
  });

  test('stop sends stopHotspot', () async {
    await service.stop();
    expect(methods(), contains('stopHotspot'));
  });

  test('joinNetwork sends ssid and password', () async {
    await service.joinNetwork('MyNet', 'pass123');
    final join = calls.where((c) => c.method == 'joinNetwork').single;
    expect((join.arguments as Map)['ssid'], 'MyNet');
    expect((join.arguments as Map)['password'], 'pass123');
  });
}
