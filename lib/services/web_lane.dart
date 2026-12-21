import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

import '../core/errors.dart';
import '../core/file_names.dart';
import '../core/protocol.dart';
import '../core/resume.dart';
import '../core/sender.dart';
import '../core/zip_stream.dart';
import '../engine/transfer_engine.dart';
import 'transfer_hub.dart';
import 'web_page.dart';

/// No app needed: a page on the local network that a browser opens with a
/// link (or its QR code). The browser can take what is in your hand and
/// pass you files, which arrive as an offer like any other.
///
/// The link carries a one-time code; without it every address answers 404.
/// Plain HTTP, local network only, and only while it is open.
class WebLane extends ChangeNotifier implements ExternalLane {
  WebLane(this.hub, {this.preferredPort = defaultPort, AssetBundle? bundle, this.pollTimeout = const Duration(seconds: 20)})
      : _bundle = bundle ?? rootBundle;

  static const defaultPort = 53320;

  final TransferHub hub;
  final int preferredPort;
  final AssetBundle _bundle;

  /// A browser that stops asking about its offer for this long has left.
  final Duration pollTimeout;

  HttpServer? _server;
  String? _code;
  Timer? _sweeper;

  /// Why the page could not open, if it could not.
  String? error;

  /// The browser may download what is in your hand.
  bool allowTake = true;

  /// The browser may pass files here.
  bool allowGive = true;

  /// Addresses that opened the page, with when they were last seen.
  final visitors = <String, DateTime>{};

  final _uploads = <String, _Upload>{};
  final _downloads = <String, _Download>{};
  final _ids = <String, String>{};
  final _taken = <String>{};
  final _fonts = <String, Uint8List>{};

  bool get isOpen => _server != null;
  int? get port => _server?.port;

  /// The one-time code in the link.
  String? get code => _code;

  /// One link per network this device is on.
  List<String> get links {
    final s = _server;
    if (s == null) return const [];
    return [
      for (final a in hub.lan.addresses)
        if (a.type == InternetAddressType.IPv4) 'http://${a.address}:${s.port}/$_code',
    ];
  }

  Future<void> open() async {
    if (isOpen) return;
    error = null;
    HttpServer? server;
    try {
      server = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } on SocketException {
      try {
        server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      } on SocketException catch (e) {
        error = 'Could not open the page: ${e.osError?.message ?? e.message}';
        notifyListeners();
        return;
      }
    }
    server.idleTimeout = const Duration(seconds: 30);
    _server = server;
    _code = _newCode();
    server.listen(_handle, onError: (_) {});
    _sweeper = Timer.periodic(const Duration(seconds: 5), (_) => _sweep());
    notifyListeners();
  }

  /// Closes the page and stops whatever it was doing.
  Future<void> close() async {
    final server = _server;
    if (server == null) return;
    _server = null;
    _code = null;
    _sweeper?.cancel();
    _sweeper = null;
    visitors.clear();
    for (final u in _uploads.values.toList()) {
      if (u.state == _UpState.waiting) {
        _withdraw(u, 'The page was closed.');
      } else if (u.state == _UpState.rolling) {
        _stopUpload(u, StopKind.cancelled, 'The page was closed.');
      }
    }
    for (final d in _downloads.values.toList()) {
      _stopDownload(d, StopKind.cancelled, 'The page was closed.');
    }
    notifyListeners();
    await server.close(force: true);
  }

  void setAllowTake(bool v) {
    allowTake = v;
    notifyListeners();
  }

  void setAllowGive(bool v) {
    allowGive = v;
    notifyListeners();
  }

  @override
  void dispose() {
    unawaited(close());
    super.dispose();
  }

  static String _newCode() {
    const letters = 'abcdefghjkmnpqrstuvwxyz23456789';
    final r = Random.secure();
    return String.fromCharCodes(Iterable.generate(8, (_) => letters.codeUnitAt(r.nextInt(letters.length))));
  }

  // ------------------------------------------------------------- requests

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    res.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer')
      ..set('X-Frame-Options', 'DENY');
    try {
      final segs = req.uri.pathSegments.where((s) => s.isNotEmpty).toList();
      if (_code == null || segs.isEmpty || segs.first != _code) {
        return await _text(res, 404, 'Nothing here.');
      }
      _seen(req);
      final rest = segs.sublist(1);
      switch ((req.method, rest)) {
        case ('GET', []):
          return await _page(res);
        case ('GET', ['font', final w]):
          return await _font(res, w);
        case ('GET', ['state']):
          return await _json(res, 200, _state());
        case ('GET', ['file', final id, ...]):
          return await _downloadOne(req, id);
        case ('GET', ['all.zip']):
          return await _downloadAll(req);
        case ('POST', ['offer']):
          return await _offer(req);
        case ('GET', ['offer', final id]):
          final u = _uploads[id];
          u?.lastSeen = DateTime.now();
          return await _json(res, 200, {'state': u?.state.name ?? 'gone'});
        case ('DELETE', ['offer', final id]):
          final u = _uploads[id];
          if (u != null && u.state == _UpState.waiting) _withdraw(u, 'The browser took it back.');
          if (u != null && u.state == _UpState.rolling) {
            _stopUpload(u, StopKind.cancelled, 'The browser stopped passing.');
          }
          return await _json(res, 200, {'state': u?.state.name ?? 'gone'});
        case ('PUT', ['up', final id, final index]):
          return await _receive(req, id, int.tryParse(index) ?? -1);
        default:
          return await _text(res, 404, 'Nothing here.');
      }
    } catch (_) {
      try {
        res.statusCode = HttpStatus.internalServerError;
        await res.close();
      } catch (_) {
        // The connection is already gone.
      }
    }
  }

  void _seen(HttpRequest req) {
    final ip = req.connectionInfo?.remoteAddress.address;
    if (ip == null) return;
    final fresh = !visitors.containsKey(ip);
    visitors[ip] = DateTime.now();
    if (fresh) notifyListeners();
  }

  Future<void> _text(HttpResponse res, int status, String text) async {
    res
      ..statusCode = status
      ..headers.contentType = ContentType.text
      ..write(text);
    await res.close();
  }

  Future<void> _json(HttpResponse res, int status, Object body) async {
    res
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(jsonEncode(body));
    await res.close();
  }

  Future<void> _page(HttpResponse res) async {
    res.headers
      ..contentType = ContentType.html
      ..set('Content-Security-Policy',
          "default-src 'self'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'");
    res.write(webPage(base: '/$_code', name: htmlEscape(hub.lan.identity.name)));
    await res.close();
  }

  Future<void> _font(HttpResponse res, String weight) async {
    final file = switch (weight) {
      '400' => 'Regular',
      '600' => 'SemiBold',
      '700' => 'Bold',
      _ => null,
    };
    if (file == null) return _text(res, 404, 'Nothing here.');
    var bytes = _fonts[file];
    if (bytes == null) {
      final data = await _bundle.load('assets/fonts/InstrumentSans-$file.ttf');
      bytes = _fonts[file] = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    }
    res.headers
      ..contentType = ContentType('font', 'ttf')
      ..set(HttpHeaders.cacheControlHeader, 'max-age=86400');
    res.add(bytes);
    await res.close();
  }

  // ---------------------------------------------------------------- state

  /// A short stable id for each item in the hand.
  String _idOf(SendItem i) => _ids.putIfAbsent(i.path, () => '${_ids.length + 1}');

  Map<String, Object?> _state() {
    final hand = allowTake ? hub.ramp : const <SendItem>[];
    return {
      'name': hub.lan.identity.name,
      'take': allowTake,
      'give': allowGive,
      'hand': [
        for (final i in hand) {'id': _idOf(i), 'name': i.relativePath, 'size': i.size},
      ],
      'handBytes': hand.fold<int>(0, (s, i) => s + i.size),
    };
  }

  /// What the browser is, for the name the user sees.
  static PeerInfo _peer(HttpRequest req) {
    final ua = req.headers.value(HttpHeaders.userAgentHeader) ?? '';
    final what = ua.contains('iPhone')
        ? 'iPhone'
        : ua.contains('iPad')
            ? 'iPad'
            : ua.contains('Android')
                ? 'Android'
                : ua.contains('CrOS')
                    ? 'Chromebook'
                    : ua.contains('Windows')
                        ? 'Windows'
                        : ua.contains('Mac OS X')
                            ? 'Mac'
                            : ua.contains('Linux')
                                ? 'Linux'
                                : null;
    return PeerInfo(id: '', name: what == null ? 'Browser' : 'Browser on $what', os: 'WEB');
  }

  // ------------------------------------------------------------ downloads

  Future<void> _downloadOne(HttpRequest req, String id) async {
    if (!allowTake) return _text(req.response, 403, 'Taking files is turned off.');
    SendItem? item;
    for (final i in hub.ramp) {
      if (_idOf(i) == id) item = i;
    }
    if (item == null) return _text(req.response, 404, 'That file is no longer in its hand.');
    final name = p.posix.basename(item.relativePath);
    await _send(
      req,
      [item],
      name: name,
      type: ContentType.binary,
      length: item.size,
      body: (d) => File(item!.path).openRead(0, item.size),
    );
  }

  Future<void> _downloadAll(HttpRequest req) async {
    if (!allowTake) return _text(req.response, 403, 'Taking files is turned off.');
    final items = hub.ramp;
    if (items.isEmpty) return _text(req.response, 404, 'Nothing in its hand.');
    final zip = ZipStream([for (final i in items) ZipEntry(name: i.relativePath, path: i.path, size: i.size)]);
    final name = '${sanitizeComponent(hub.lan.identity.name).isEmpty ? 'Hyperlane' : sanitizeComponent(hub.lan.identity.name)} files.zip';
    await _send(
      req,
      items,
      name: name,
      type: ContentType('application', 'zip'),
      length: zip.length,
      body: (d) => zip.bytes(
        onData: (sent) => d.progress(sent),
        onFileDone: d.fileDone,
      ),
      zipped: true,
    );
  }

  /// Streams [body] to the browser and follows it as a send in the hub.
  Future<void> _send(
    HttpRequest req,
    List<SendItem> items, {
    required String name,
    required ContentType type,
    required int length,
    required Stream<List<int>> Function(_Download d) body,
    bool zipped = false,
  }) async {
    final res = req.response;
    final id = newId();
    final d = _Download(this, id, items.fold(0, (s, i) => s + i.size));
    _downloads[id] = d;
    hub.startExternalSend(id: id, peer: _peer(req), items: items, lane: this);
    res.headers
      ..contentType = type
      ..set('Content-Disposition', _disposition(name));
    res.contentLength = length;
    try {
      var sent = 0;
      final source = body(d);
      final guarded = source.map((chunk) {
        if (d.over) throw const _Stopped();
        if (!zipped) {
          sent += chunk.length;
          d.progress(sent);
        }
        return chunk;
      });
      await res.addStream(guarded);
      await res.close();
      if (!zipped) d.fileDone(0);
      d.complete();
    } catch (_) {
      _stopDownload(d, StopKind.cancelled, 'The browser stopped the download.');
      try {
        await res.close();
      } catch (_) {
        // Cut off on purpose: the browser sees an incomplete download.
      }
    }
  }

  static String _disposition(String name) {
    final ascii = name.replaceAll(RegExp(r'[^\x20-\x7E]|["\\]'), '_');
    return 'attachment; filename="$ascii"; filename*=UTF-8\'\'${Uri.encodeComponent(name)}';
  }

  void _stopDownload(_Download d, StopKind kind, String reason) {
    if (d.over) return;
    d.over = true;
    _downloads.remove(d.id);
    hub.feed(TransferStopped(d.id, kind, reason));
    hub.detachExternal(d.id);
  }

  // -------------------------------------------------------------- uploads

  Future<void> _offer(HttpRequest req) async {
    if (!allowGive) return _text(req.response, 403, 'Passing files here is turned off.');
    final raw = await _readSmall(req, 2 << 20);
    final files = <OfferFile>[];
    try {
      final body = jsonDecode(utf8.decode(raw ?? const []));
      for (final f in (body as Map)['files'] as List) {
        final name = (f as Map)['name'];
        final size = f['size'];
        if (name is! String || size is! int || size < 0) throw const FormatException();
        files.add(OfferFile(path: name.replaceAll('\\', '/'), size: size));
      }
    } catch (_) {
      return _text(req.response, 400, 'That offer could not be read.');
    }
    if (files.isEmpty || files.length > Hl.maxFiles) return _text(req.response, 400, 'No files, or too many.');
    final id = newId();
    final ip = req.connectionInfo?.remoteAddress.address ?? 'unknown';
    final u = _Upload(id, files, _peer(req), ip);
    _uploads[id] = u;
    hub.attachExternal(id, this);
    hub.feed(OfferReceived(id: id, from: u.peer, files: files, address: ip));
    return _json(req.response, 200, {'id': id});
  }

  Future<List<int>?> _readSmall(HttpRequest req, int max) async {
    final b = BytesBuilder(copy: false);
    await for (final chunk in req) {
      b.add(chunk);
      if (b.length > max) return null;
    }
    return b.takeBytes();
  }

  @override
  void answered(String id, String? saveDir) {
    final u = _uploads[id];
    if (u == null || u.state != _UpState.waiting) return;
    if (saveDir == null) {
      u.state = _UpState.declined;
      hub.detachExternal(id);
      return;
    }
    u
      ..state = _UpState.rolling
      ..lastSeen = DateTime.now()
      ..started = DateTime.now()
      ..targets = [
        for (final f in u.files) uniquePath(saveDir, sanitizeRelativePath(f.path), taken: _taken),
      ];
    hub.feed(TransferRolling(id));
  }

  Future<void> _receive(HttpRequest req, String id, int index) async {
    final u = _uploads[id];
    if (u == null || u.state != _UpState.rolling || index < 0 || index >= u.files.length || u.done.contains(index)) {
      await req.drain<void>().catchError((_) {});
      return _json(req.response, 409, {'state': u?.state.name ?? 'gone'});
    }
    final size = u.files[index].size;
    final target = u.targets[index];
    final part = File('$target${ResumeStore.partSuffix}');
    IOSink? sink;
    var got = 0;
    try {
      await part.parent.create(recursive: true);
      sink = part.openWrite();
      u.current = part;
      await for (final chunk in req) {
        if (u.state != _UpState.rolling) throw const _Stopped();
        got += chunk.length;
        if (got > size) throw const _Stopped();
        sink.add(chunk);
        u.lastSeen = DateTime.now();
        u.progress(hub, u.base + got);
      }
      await sink.close();
      sink = null;
      if (got != size) throw const _Stopped();
      await part.rename(target);
      u.current = null;
      u.done.add(index);
      u.base += size;
      u.progress(hub, u.base, force: true, finished: [index]);
      if (u.done.length == u.files.length) _completeUpload(u);
      return await _json(req.response, 200, {'state': u.state.name});
    } catch (_) {
      try {
        await sink?.close();
      } catch (_) {}
      try {
        if (part.existsSync()) part.deleteSync();
      } catch (_) {}
      u.current = null;
      if (u.state == _UpState.rolling) _stopUpload(u, StopKind.cancelled, 'The browser stopped passing.');
      try {
        return await _json(req.response, 409, {'state': u.state.name});
      } catch (_) {
        return;
      }
    }
  }

  void _completeUpload(_Upload u) {
    u.state = _UpState.done;
    _release(u);
    hub.feed(TransferCompleted(
      id: u.id,
      bytes: u.base,
      elapsed: DateTime.now().difference(u.started ?? DateTime.now()),
      savedPaths: u.targets,
    ));
    hub.detachExternal(u.id);
  }

  void _withdraw(_Upload u, String reason) {
    u.state = _UpState.gone;
    hub.feed(OfferWithdrawn(u.id, reason));
    hub.detachExternal(u.id);
  }

  void _stopUpload(_Upload u, StopKind kind, String reason) {
    if (u.state != _UpState.rolling) return;
    u.state = _UpState.cancelled;
    final part = u.current;
    if (part != null) {
      try {
        if (part.existsSync()) part.deleteSync();
      } catch (_) {}
    }
    _release(u);
    hub.feed(TransferStopped(u.id, kind, reason));
    hub.detachExternal(u.id);
  }

  void _release(_Upload u) {
    for (final t in u.targets) {
      _taken.remove(t.toLowerCase());
    }
  }

  /// Offers whose browser went away, and uploads that stalled.
  void _sweep() {
    final now = DateTime.now();
    for (final u in _uploads.values.toList()) {
      final quiet = now.difference(u.lastSeen);
      if (u.state == _UpState.waiting && quiet > pollTimeout) {
        _withdraw(u, 'The browser left the page.');
      } else if (u.state == _UpState.rolling && quiet > pollTimeout * 3) {
        _stopUpload(u, StopKind.failed, 'The browser stopped answering.');
      }
      if (u.state != _UpState.waiting && u.state != _UpState.rolling && quiet > const Duration(minutes: 5)) {
        _uploads.remove(u.id);
      }
    }
    final cutoff = now.subtract(const Duration(minutes: 10));
    final before = visitors.length;
    visitors.removeWhere((_, seen) => seen.isBefore(cutoff));
    if (visitors.length != before) notifyListeners();
  }

  // --------------------------------------------------- answers from the app

  @override
  void cancel(String id) {
    final u = _uploads[id];
    if (u != null) {
      if (u.state == _UpState.rolling) _stopUpload(u, StopKind.cancelled, 'You cancelled the transfer.');
      return;
    }
    final d = _downloads[id];
    if (d != null) _stopDownload(d, StopKind.cancelled, 'You cancelled the transfer.');
  }
}

class _Stopped implements Exception {
  const _Stopped();
}

enum _UpState { waiting, rolling, done, declined, cancelled, gone }

class _Upload {
  _Upload(this.id, this.files, this.peer, this.address);

  final String id;
  final List<OfferFile> files;
  final PeerInfo peer;
  final String address;
  _UpState state = _UpState.waiting;
  DateTime lastSeen = DateTime.now();
  DateTime? started;
  List<String> targets = const [];
  final done = <int>{};

  /// Bytes of the files already finished.
  int base = 0;

  /// The file being written, if any.
  File? current;
  DateTime _lastReport = DateTime.fromMillisecondsSinceEpoch(0);

  void progress(TransferHub hub, int bytes, {bool force = false, List<int> finished = const []}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastReport) < const Duration(milliseconds: 250)) return;
    _lastReport = now;
    hub.feed(TransferProgress(id: id, bytes: bytes, finishedFiles: finished, partialFiles: const {}));
  }
}

class _Download {
  _Download(this.lane, this.id, this.total);

  final WebLane lane;
  final String id;
  final int total;
  final DateTime started = DateTime.now();
  bool over = false;
  int _sent = 0;
  final _finished = <int>[];
  DateTime _lastReport = DateTime.fromMillisecondsSinceEpoch(0);

  void progress(int sent) {
    _sent = sent;
    final now = DateTime.now();
    if (now.difference(_lastReport) < const Duration(milliseconds: 250)) return;
    _lastReport = now;
    _report();
  }

  void fileDone(int index) {
    _finished.add(index);
    _report();
  }

  void _report() {
    if (over) return;
    lane.hub.feed(TransferProgress(id: id, bytes: _sent, finishedFiles: List.of(_finished), partialFiles: const {}));
    _finished.clear();
  }

  void complete() {
    if (over) return;
    over = true;
    lane._downloads.remove(id);
    lane.hub.feed(TransferCompleted(id: id, bytes: total, elapsed: DateTime.now().difference(started), savedPaths: const []));
    lane.hub.detachExternal(id);
  }
}
