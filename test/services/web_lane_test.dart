import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/sender.dart';
import 'package:hyperlane/services/lan_service.dart';
import 'package:hyperlane/services/logbook.dart';
import 'package:hyperlane/services/settings_store.dart';
import 'package:hyperlane/services/transfer_hub.dart';
import 'package:hyperlane/services/web_lane.dart';
import 'package:path/path.dart' as p;

import '../widget_test.dart' show FakeEngine;

void main() {
  late Directory tmp;
  late TransferHub hub;
  late WebLane web;
  late HttpClient http;

  setUp(() async {
    tmp = Directory.systemTemp.createTempSync('hl-web-');
    hub = TransferHub(
      lan: LanService(engine: FakeEngine()),
      settings: SettingsStore(),
      logbook: Logbook(persist: false),
      resolveSaveDir: (_) async => (dir: p.join(tmp.path, 'inbox'), note: null),
      freeSpace: (_) async => null,
    );
    web = WebLane(hub, preferredPort: 0);
    await web.open();
    http = HttpClient();
  });

  tearDown(() async {
    http.close(force: true);
    await web.close();
    tmp.deleteSync(recursive: true);
  });

  String url(String path) => 'http://127.0.0.1:${web.port}/${web.code}$path';

  Future<(int, List<int>)> get(String u, {String? agent}) async {
    final req = await http.getUrl(Uri.parse(u));
    if (agent != null) req.headers.set(HttpHeaders.userAgentHeader, agent);
    final res = await req.close();
    final body = await res.fold<List<int>>([], (a, b) => a..addAll(b));
    return (res.statusCode, body);
  }

  Future<(int, Map)> send(String method, String u, {Object? json, List<int>? bytes}) async {
    final req = await http.openUrl(method, Uri.parse(u));
    req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)');
    if (json != null) req.write(jsonEncode(json));
    if (bytes != null) req.add(bytes);
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    return (res.statusCode, text.startsWith('{') ? jsonDecode(text) as Map : const {});
  }

  Future<void> until(bool Function() ok) async {
    for (var i = 0; i < 100 && !ok(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    expect(ok(), isTrue);
  }

  File file(String name, List<int> data) => File(p.join(tmp.path, name))..writeAsBytesSync(data);

  test('only the link with the code opens the page', () async {
    expect((await get('http://127.0.0.1:${web.port}/')).$1, 404);
    expect((await get('http://127.0.0.1:${web.port}/wrongcode')).$1, 404);
    final (status, body) = await get(url(''));
    expect(status, 200);
    expect(utf8.decode(body), contains('Pass to'));
  });

  test('a browser downloads one file, and all of them as a zip', () async {
    final a = file('a.txt', utf8.encode('hello there'));
    final b = file('b.bin', List.generate(5000, (i) => i % 256));
    hub.addItems([
      SendItem(path: a.path, relativePath: 'a.txt', size: 11),
      SendItem(path: b.path, relativePath: 'stuff/b.bin', size: 5000),
    ]);

    final (_, stateBody) = await get(url('/state'));
    final state = jsonDecode(utf8.decode(stateBody)) as Map;
    final hand = state['hand'] as List;
    expect(hand.map((f) => f['name']), ['a.txt', 'stuff/b.bin']);
    expect(state['handBytes'], 5011);

    final (status, body) = await get(url('/file/${hand[0]['id']}/a.txt'), agent: 'Mozilla/5.0 (Windows NT 10.0)');
    expect(status, 200);
    expect(utf8.decode(body), 'hello there');
    await until(() => hub.transfers.any((t) => t.stage == TransferStage.done));
    final t = hub.transfers.first;
    expect(t.sending, isTrue);
    expect(t.peer.name, 'Browser on Windows');

    final (zipStatus, zip) = await get(url('/all.zip'));
    expect(zipStatus, 200);
    expect(zip.sublist(0, 4), [0x50, 0x4b, 0x03, 0x04]);
    await until(() => hub.transfers.where((t) => t.stage == TransferStage.done).length == 2);
    expect(hub.logbook.trips.length, 2);
  });

  test('taking can be turned off', () async {
    final a = file('a.txt', utf8.encode('x'));
    hub.addItems([SendItem(path: a.path, relativePath: 'a.txt', size: 1)]);
    web.setAllowTake(false);
    final (_, stateBody) = await get(url('/state'));
    expect((jsonDecode(utf8.decode(stateBody)) as Map)['hand'], isEmpty);
    expect((await get(url('/all.zip'))).$1, 403);
  });

  test('a browser passes files: an offer, Catch it, then the files land', () async {
    final (status, offer) = await send('POST', url('/offer'), json: {
      'files': [
        {'name': 'photo.jpg', 'size': 4},
        {'name': '../../escape.txt', 'size': 3},
      ],
    });
    expect(status, 200);
    final id = offer['id'] as String;
    await until(() => hub.offers.isNotEmpty);
    expect(hub.offers.single.from.name, 'Browser on iPhone');
    expect((await send('GET', url('/offer/$id'))).$2['state'], 'waiting');

    final t = await hub.accept(id);
    expect(t, isNotNull);
    expect((await send('GET', url('/offer/$id'))).$2['state'], 'rolling');

    expect((await send('PUT', url('/up/$id/0'), bytes: [1, 2, 3, 4])).$1, 200);
    expect((await send('PUT', url('/up/$id/1'), bytes: utf8.encode('abc'))).$1, 200);
    await until(() => t!.stage == TransferStage.done);

    final inbox = p.join(tmp.path, 'inbox');
    expect(File(p.join(inbox, 'photo.jpg')).readAsBytesSync(), [1, 2, 3, 4]);
    expect(File(p.join(inbox, 'escape.txt')).readAsStringSync(), 'abc');
    expect(t!.savedPaths, hasLength(2));
    expect(hub.logbook.trips.single.peerName, 'Browser on iPhone');
  });

  test('Not now tells the browser, and a closed page withdraws a waiting offer', () async {
    final first = (await send('POST', url('/offer'), json: {
      'files': [
        {'name': 'a', 'size': 1},
      ],
    }))
        .$2['id'] as String;
    await until(() => hub.offers.isNotEmpty);
    hub.decline(first);
    expect((await send('GET', url('/offer/$first'))).$2['state'], 'declined');

    await send('POST', url('/offer'), json: {
      'files': [
        {'name': 'b', 'size': 1},
      ],
    });
    await until(() => hub.offers.isNotEmpty);
    await web.close();
    await until(() => hub.offers.isEmpty);
  });

  test('stopping it in the app stops the upload and keeps nothing half-written', () async {
    final id = (await send('POST', url('/offer'), json: {
      'files': [
        {'name': 'big.bin', 'size': 10},
      ],
    }))
        .$2['id'] as String;
    await until(() => hub.offers.isNotEmpty);
    final t = (await hub.accept(id))!;
    hub.cancel(id);
    expect(t.stage, TransferStage.cancelled);
    expect((await send('PUT', url('/up/$id/0'), bytes: List.filled(10, 7))).$1, 409);
    expect(File(p.join(tmp.path, 'inbox', 'big.bin')).existsSync(), isFalse);
  });

  test('a body longer than offered is refused', () async {
    final id = (await send('POST', url('/offer'), json: {
      'files': [
        {'name': 'small.txt', 'size': 2},
      ],
    }))
        .$2['id'] as String;
    await until(() => hub.offers.isNotEmpty);
    final t = (await hub.accept(id))!;
    expect((await send('PUT', url('/up/$id/0'), bytes: List.filled(50, 1))).$1, 409);
    expect(t.stage, TransferStage.cancelled);
    expect(Directory(p.join(tmp.path, 'inbox')).listSync(), isEmpty);
  });

  test('passing can be turned off', () async {
    web.setAllowGive(false);
    expect((await send('POST', url('/offer'), json: {'files': []})).$1, 403);
  });
}
