import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/hotspot_code.dart';

void main() {
  test('round trips ssid, password, host and port', () {
    final code = HotspotCode(
      ssid: 'Hyperlane-ABCD',
      password: 'hunter2',
      host: InternetAddress('192.168.43.1'),
      port: 53318,
    );
    final text = code.encode();
    expect(text, startsWith('hyperlane://hotspot?'));
    final back = HotspotCode.parse(text)!;
    expect(back.ssid, 'Hyperlane-ABCD');
    expect(back.password, 'hunter2');
    expect(back.host, InternetAddress('192.168.43.1'));
    expect(back.port, 53318);
  });

  test('password is optional', () {
    final code = HotspotCode(ssid: 'OpenNet', host: InternetAddress('10.0.0.1'));
    final back = HotspotCode.parse(code.encode())!;
    expect(back.password, '');
  });

  test('ignores codes that are not Hyperlane hotspot codes', () {
    for (final text in [
      'https://example.com/?s=net&p=pass&a=1.2.3.4&P=53318',
      'hyperlane://connect?s=net&p=pass&a=1.2.3.4&P=53318',
      'hyperlane://hotspot?p=pass&a=1.2.3.4&P=53318',
      'hyperlane://hotspot?s=&p=pass&a=1.2.3.4&P=53318',
      'hyperlane://hotspot?s=net&p=pass&a=&P=53318',
      'hyperlane://hotspot?s=net&p=pass&a=not-an-ip&P=53318',
      'hyperlane://hotspot?s=net&p=pass&a=1.2.3.4&P=0',
      'hyperlane://hotspot?s=net&p=pass&a=1.2.3.4&P=70000',
      'plain text',
      '',
    ]) {
      expect(HotspotCode.parse(text), isNull, reason: text);
    }
  });

  test('drops entries with a bad host but keeps a valid port', () {
    final code = HotspotCode.parse('hyperlane://hotspot?s=net&p=pass&a=bad&a=192.168.0.9&P=4000')!;
    expect(code.ssid, 'net');
    expect(code.host, InternetAddress('192.168.0.9'));
    expect(code.port, 4000);
  });
}
