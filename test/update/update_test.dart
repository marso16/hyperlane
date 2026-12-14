import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/update/update_checker.dart';
import 'package:hyperlane/update/version.dart';

Version v(String s) => Version.tryParse(s)!;

Map<String, Object?> release(String tag, {bool pre = false, bool draft = false,
    List<String> assets = const ['hyperlane-arm64-v8a.apk', 'hyperlane-windows-x64.zip']}) {
  return {
    'tag_name': tag,
    'prerelease': pre,
    'draft': draft,
    'html_url': 'https://github.com/marso16/hyperlane/releases/tag/$tag',
    'body': 'notes for $tag',
    'assets': [
      for (final a in assets)
        {
          'name': a,
          'size': 1234,
          'digest': 'sha256:${'ab' * 32}',
          'browser_download_url': 'https://github.com/marso16/hyperlane/releases/download/$tag/$a',
        },
    ],
  };
}

void main() {
  group('Version', () {
    test('parses tags and Flutter versions', () {
      expect(v('v0.1.0').toString(), '0.1.0');
      expect(v('0.2.0+17').toString(), '0.2.0');
      expect(v('1.2').toString(), '1.2.0');
      expect(v('v1.0.0-beta.2').pre, ['beta', '2']);
      expect(Version.tryParse('latest'), isNull);
      expect(Version.tryParse('1.x'), isNull);
    });

    test('orders correctly', () {
      final sorted = [
        '1.0.0', '0.10.0', '0.2.0', '1.0.0-rc.1', '1.0.0-beta.11', '1.0.0-beta.2',
        '1.0.0-alpha', '0.2.1',
      ].map(v).toList()
        ..sort();
      expect(sorted.map((e) => '$e'), [
        '0.2.0', '0.2.1', '0.10.0', '1.0.0-alpha', '1.0.0-beta.2', '1.0.0-beta.11',
        '1.0.0-rc.1', '1.0.0',
      ]);
      expect(v('v0.1.0') == v('0.1.0+5'), isTrue);
    });
  });

  group('pickUpdate', () {
    const asset = 'hyperlane-arm64-v8a.apk';

    test('picks the newest release above the current one', () {
      final u = pickUpdate(
        [release('v0.3.0', pre: true), release('v0.2.0', pre: true), release('v0.1.0', pre: true)],
        current: v('0.1.0'),
        assetName: asset,
      )!;
      expect(u.version, v('0.3.0'));
      expect(u.preRelease, isTrue);
      expect(u.asset.sha256, 'ab' * 32);
      expect(u.asset.url.path, endsWith('/v0.3.0/$asset'));
    });

    test('returns null when up to date', () {
      expect(pickUpdate([release('v0.1.0')], current: v('0.1.0'), assetName: asset), isNull);
      expect(pickUpdate([release('v0.1.0')], current: v('0.2.0'), assetName: asset), isNull);
    });

    test('skips drafts, odd tags, missing assets and optional pre-releases', () {
      final list = [
        release('v9.0.0', draft: true),
        release('nightly'),
        release('v5.0.0', assets: ['hyperlane-x86_64.apk']),
        release('v4.0.0', pre: true),
        release('v0.5.0'),
      ];
      expect(pickUpdate(list, current: v('0.1.0'), assetName: asset)!.version, v('4.0.0'));
      expect(
        pickUpdate(list, current: v('0.1.0'), assetName: asset, includePreReleases: false)!
            .version,
        v('0.5.0'),
      );
    });

    test('tolerates garbage', () {
      expect(pickUpdate(null, current: v('0.1.0'), assetName: asset), isNull);
      expect(pickUpdate({'message': 'Not Found'}, current: v('0.1.0'), assetName: asset), isNull);
      expect(pickUpdate([1, 'x', {}], current: v('0.1.0'), assetName: asset), isNull);
    });
  });

  group('download', () {
    late HttpServer server;
    late Directory tmp;
    final payload = Uint8List.fromList(List.generate(300000, (i) => (i * 7) & 255));
    var serve = payload;

    setUp(() async {
      serve = payload;
      tmp = await Directory.systemTemp.createTemp('hl_upd');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((req) {
        req.response.add(serve);
        req.response.close();
      });
    });
    tearDown(() async {
      await server.close(force: true);
      await tmp.delete(recursive: true);
    });

    AvailableUpdate upd({String? digest, int? size}) => AvailableUpdate(
          version: v('0.2.0'),
          tag: 'v0.2.0',
          notes: '',
          preRelease: true,
          page: Uri.parse('https://example.invalid'),
          asset: ReleaseAsset(
            name: 'hyperlane-windows-x64.zip',
            url: Uri.parse('http://127.0.0.1:${server.port}/file'),
            size: size ?? payload.length,
            sha256: digest,
          ),
        );

    test('saves a verified file and reports progress', () async {
      final checker = UpdateChecker();
      var last = 0;
      final f = await checker.download(
        upd(digest: sha256.convert(payload).toString()),
        tmp,
        onProgress: (r, t) => last = r,
      );
      expect(await f.readAsBytes(), payload);
      expect(last, payload.length);
      checker.close();
    });

    test('rejects a tampered file and leaves nothing behind', () async {
      final checker = UpdateChecker();
      await expectLater(
        checker.download(upd(digest: 'ff' * 32), tmp),
        throwsA(isA<UpdateException>().having((e) => e.message, 'message', contains('Checksum'))),
      );
      expect(tmp.listSync(), isEmpty);
      checker.close();
    });

    test('rejects truncated downloads and unverifiable releases', () async {
      final checker = UpdateChecker();
      serve = Uint8List.sublistView(payload, 0, 1000);
      await expectLater(
        checker.download(upd(digest: sha256.convert(payload).toString()), tmp),
        throwsA(isA<UpdateException>()),
      );
      await expectLater(checker.download(upd(), tmp), throwsA(isA<UpdateException>()));
      expect(tmp.listSync(), isEmpty);
      checker.close();
    });
  });
}
