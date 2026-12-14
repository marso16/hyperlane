import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/services/firewall.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/firewall');
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  group('FirewallStatus', () {
    test('open when the firewall is off', () {
      final s = FirewallStatus.fromMap({'firewallOn': false})!;
      expect(s.closed, isFalse);
    });

    test('closed without an allow rule', () {
      final s = FirewallStatus.fromMap({'firewallOn': true, 'allowed': false})!;
      expect(s.closed, isTrue);
    });

    test('a block rule wins over an allow rule', () {
      final s = FirewallStatus.fromMap({'firewallOn': true, 'allowed': true, 'blocked': true})!;
      expect(s.closed, isTrue);
    });

    test('open with an allow rule', () {
      final s = FirewallStatus.fromMap({'firewallOn': true, 'allowed': true, 'publicNetwork': true})!;
      expect(s.closed, isFalse);
      expect(s.publicNetwork, isTrue);
    });

    test('errors and junk give no status', () {
      expect(FirewallStatus.fromMap({'error': 'no COM'}), isNull);
      expect(FirewallStatus.fromMap(null), isNull);
      expect(FirewallStatus.fromMap('x'), isNull);
    });
  });

  group('FirewallMonitor', () {
    test('does nothing when disabled', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (_) async {
        calls++;
        return null;
      });
      final m = FirewallMonitor(channel: channel, enabled: false);
      await m.check(force: true);
      expect(await m.fix(), isFalse);
      expect(calls, 0);
      expect(m.closed, isFalse);
    });

    test('check reads the status and rate limits', () async {
      var calls = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls++;
        return {'firewallOn': true, 'allowed': false};
      });
      final m = FirewallMonitor(channel: channel, enabled: true);
      await m.check(force: true);
      expect(m.closed, isTrue);
      await m.check();
      expect(calls, 1);
      await m.check(force: true);
      expect(calls, 2);
    });

    test('fix waits for the rule to appear', () async {
      var allowed = false;
      var polls = 0;
      Object? fixArgs;
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'fixFirewall':
            fixArgs = call.arguments;
            return true;
          case 'firewallStatus':
            if (++polls == 3) allowed = true;
            return {'firewallOn': true, 'allowed': allowed};
        }
        return null;
      });
      final m = FirewallMonitor(channel: channel, enabled: true, pollInterval: Duration.zero);
      final seen = <bool>[];
      m.addListener(() => seen.add(m.fixing));
      expect(await m.fix(includePublic: true), isTrue);
      expect(fixArgs, {'includePublic': true});
      expect(m.closed, isFalse);
      expect(m.fixing, isFalse);
      expect(seen.first, isTrue);
      expect(polls, 3);
    });

    test('fix reports a declined prompt', () async {
      messenger.setMockMethodCallHandler(channel, (call) async => false);
      final m = FirewallMonitor(channel: channel, enabled: true);
      expect(await m.fix(), isFalse);
      expect(m.fixing, isFalse);
    });
  });
}
