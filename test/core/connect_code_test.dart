import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/connect_code.dart';

void main() {
  test('round trips addresses and port', () {
    const code = ConnectCode(addresses: ['192.168.1.20', '10.0.0.5'], port: 53318);
    final text = code.encode();
    expect(text, startsWith('hyperlane://connect?'));
    final back = ConnectCode.parse(text)!;
    expect(back.addresses, ['192.168.1.20', '10.0.0.5']);
    expect(back.port, 53318);
  });

  test('keeps at most four addresses', () {
    final code = ConnectCode(addresses: [for (var i = 1; i <= 6; i++) '10.0.0.$i']);
    expect(ConnectCode.parse(code.encode())!.addresses, hasLength(4));
  });

  test('ignores codes that are not Hyperlane codes', () {
    for (final text in [
      'https://example.com/?a=1.2.3.4&p=53318',
      'hyperlane://other?a=1.2.3.4&p=53318',
      'hyperlane://connect?a=1.2.3.4',
      'hyperlane://connect?a=1.2.3.4&p=0',
      'hyperlane://connect?a=1.2.3.4&p=70000',
      'hyperlane://connect?a=&p=53318',
      'hyperlane://connect?a=not-an-ip,::1&p=53318',
      'plain text',
      '',
    ]) {
      expect(ConnectCode.parse(text), isNull, reason: text);
    }
  });

  test('drops bad entries but keeps good ones', () {
    final code = ConnectCode.parse('hyperlane://connect?a=bogus,192.168.0.9&p=4000')!;
    expect(code.addresses, ['192.168.0.9']);
    expect(code.port, 4000);
  });
}
