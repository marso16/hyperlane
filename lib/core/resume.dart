import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'errors.dart';
import 'protocol.dart';
import 'xxh64.dart';

/// Which bytes of one file have arrived, as sorted, merged
/// `[start, end)` ranges.
class ByteRanges {
  ByteRanges();

  ByteRanges.full(int size) {
    if (size > 0) _r.addAll([0, size]);
  }

  final List<int> _r = [];

  bool get isEmpty => _r.isEmpty;

  int get covered {
    var n = 0;
    for (var i = 0; i < _r.length; i += 2) {
      n += _r[i + 1] - _r[i];
    }
    return n;
  }

  bool coversAll(int size) => size == 0 || (_r.length == 2 && _r[0] == 0 && _r[1] >= size);

  void add(int offset, int length) {
    if (length <= 0) return;
    var start = offset, end = offset + length;
    final out = <int>[];
    var placed = false;
    for (var i = 0; i < _r.length; i += 2) {
      final s = _r[i], e = _r[i + 1];
      if (e < start) {
        out.addAll([s, e]);
      } else if (s > end) {
        if (!placed) {
          out.addAll([start, end]);
          placed = true;
        }
        out.addAll([s, e]);
      } else {
        // Overlapping or touching: grow the new range.
        if (s < start) start = s;
        if (e > end) end = e;
      }
    }
    if (!placed) out.addAll([start, end]);
    _r
      ..clear()
      ..addAll(out);
  }

  /// The gaps in `[0, size)`, as (offset, length).
  List<(int, int)> missing(int size) {
    final gaps = <(int, int)>[];
    var at = 0;
    for (var i = 0; i < _r.length; i += 2) {
      if (_r[i] > at) gaps.add((at, _r[i] - at));
      at = _r[i + 1];
    }
    if (at < size) gaps.add((at, size - at));
    return gaps;
  }

  /// Every range as a segment of file [index].
  Iterable<Segment> segments(int index) sync* {
    for (var i = 0; i < _r.length; i += 2) {
      yield Segment(index, _r[i], _r[i + 1] - _r[i]);
    }
  }

  List<int> toList() => List.of(_r);

  /// Reads ranges sent by the other side, checking that they are sorted and
  /// inside a file of [size] bytes.
  static ByteRanges parse(Object? json, int size) {
    if (json is! List || json.length.isOdd || json.length > 2 * 4096) {
      throw const ProtocolException('bad byte ranges');
    }
    final r = ByteRanges();
    var last = 0;
    for (var i = 0; i < json.length; i += 2) {
      final s = json[i], e = json[i + 1];
      if (s is! int || e is! int || s < last || e <= s || e > size) {
        throw const ProtocolException('bad byte ranges');
      }
      r._r.addAll([s, e]);
      last = e;
    }
    return r;
  }
}

/// What a receiver already holds of every file in a transfer.
///
/// On the wire: `{"done": bitmap, "parts": [[i, s, e, s, e...], ...]}`,
/// where the bitmap (base64) marks complete files, so 200 000 finished
/// photos cost 25 KB, not megabytes.
class HaveMap {
  HaveMap(this.sizes) : files = [for (final _ in sizes) ByteRanges()];

  final List<int> sizes;
  final List<ByteRanges> files;

  int get bytes => files.fold(0, (s, f) => s + f.covered);

  /// Every range held, as segments (to show progress from the start).
  List<Segment> get segments => [
        for (var i = 0; i < files.length; i++) ...files[i].segments(i),
      ];

  Map<String, Object> toJson() {
    final bitmap = Uint8List((sizes.length + 7) >> 3);
    final parts = <List<int>>[];
    for (var i = 0; i < sizes.length; i++) {
      if (sizes[i] > 0 && files[i].coversAll(sizes[i])) {
        bitmap[i >> 3] |= 1 << (i & 7);
      } else if (!files[i].isEmpty) {
        parts.add([i, ...files[i].toList()]);
      }
    }
    return {'done': base64.encode(bitmap), 'parts': parts};
  }

  static HaveMap parse(Object? json, List<int> sizes) {
    if (json is! Map) throw const ProtocolException('bad resume state');
    final have = HaveMap(sizes);
    final Uint8List bitmap;
    try {
      bitmap = base64.decode(json['done'] as String? ?? '');
    } on FormatException {
      throw const ProtocolException('bad resume state');
    }
    if (bitmap.length != (sizes.length + 7) >> 3) {
      throw const ProtocolException('bad resume state');
    }
    for (var i = 0; i < sizes.length; i++) {
      if (bitmap[i >> 3] & (1 << (i & 7)) != 0) have.files[i] = ByteRanges.full(sizes[i]);
    }
    final parts = json['parts'];
    if (parts is! List) throw const ProtocolException('bad resume state');
    for (final entry in parts) {
      if (entry is! List || entry.isEmpty) throw const ProtocolException('bad resume state');
      final i = entry.first;
      if (i is! int || i < 0 || i >= sizes.length) {
        throw const ProtocolException('bad resume state');
      }
      have.files[i] = ByteRanges.parse(entry.sublist(1), sizes[i]);
    }
    return have;
  }
}

/// A fingerprint of an offer's file list, to recognise the same files when
/// they are offered again.
int filesFingerprint(List<OfferFile> files) {
  final b = BytesBuilder(copy: false);
  for (final f in files) {
    b
      ..add(utf8.encode(f.path))
      ..addByte(0)
      ..add(utf8.encode('${f.size}'))
      ..addByte(10);
  }
  return Xxh64.hash(b.takeBytes());
}

/// The fixed part of a saved, unfinished receive.
class ResumeMeta {
  const ResumeMeta({
    required this.sid,
    required this.peerId,
    required this.fingerprint,
    required this.count,
    required this.created,
    this.saveDir = '',
    this.complete = false,
  });

  final String sid;
  final String peerId;
  final int fingerprint;
  final int count;
  final DateTime created;

  /// The folder the user accepted into.
  final String saveDir;

  /// Everything arrived. Kept a little while, so a sender that lost the
  /// final "done" can still be told.
  final bool complete;

  Map<String, Object> toJson() => {
        'sid': sid,
        'peer': peerId,
        'fp': fingerprint.toRadixString(16),
        'count': count,
        'created': created.millisecondsSinceEpoch,
        'dir': saveDir,
        'complete': complete,
      };

  static ResumeMeta? fromJson(Object? m) {
    if (m is! Map) return null;
    final sid = m['sid'], peer = m['peer'], fp = m['fp'], count = m['count'], created = m['created'];
    if (!isValidId(sid) || peer is! String || fp is! String || count is! int || created is! int) {
      return null;
    }
    final fingerprint = int.tryParse(fp, radix: 16);
    if (fingerprint == null) return null;
    return ResumeMeta(
      sid: sid as String,
      peerId: peer,
      fingerprint: fingerprint,
      count: count,
      created: DateTime.fromMillisecondsSinceEpoch(created),
      saveDir: m['dir'] is String ? m['dir'] as String : '',
      complete: m['complete'] == true,
    );
  }

  ResumeMeta finished() => ResumeMeta(
        sid: sid,
        peerId: peerId,
        fingerprint: fingerprint,
        count: count,
        created: created,
        saveDir: saveDir,
        complete: true,
      );
}

/// A saved receive: where each file goes, and what has arrived.
class ResumeState {
  const ResumeState(this.meta, this.targets, this.have);
  final ResumeMeta meta;

  /// Final path of every file. Unfinished ones sit next to it as `.hlpart`.
  final List<String> targets;
  final HaveMap have;
}

/// Unfinished receives, saved in the app's own folder so that a transfer
/// cut off by a dropped connection, or by closing the app, continues where
/// it stopped instead of starting over.
///
/// Per session: `<sid>.meta` (small, read when looking for a match),
/// `<sid>.targets` (written once) and `<sid>.have` (rewritten as data
/// arrives).
class ResumeStore {
  ResumeStore(this.dir);

  final String dir;

  /// Unfinished receives older than this are dropped with their partial files.
  static const keepPartial = Duration(days: 3);

  /// Finished markers live this long.
  static const keepComplete = Duration(days: 1);

  static const partSuffix = '.hlpart';

  String _file(String sid, String ext) => p.join(dir, '$sid.$ext');

  Future<void> _write(String path, String text) async {
    await Directory(dir).create(recursive: true);
    final tmp = File('$path.tmp');
    await tmp.writeAsString(text, flush: true);
    await tmp.rename(path);
  }

  Future<void> create(ResumeMeta meta, List<String> targets, HaveMap have) async {
    await _write(_file(meta.sid, 'targets'), jsonEncode(targets));
    await saveHave(meta.sid, have);
    await _write(_file(meta.sid, 'meta'), jsonEncode(meta.toJson()));
  }

  Future<void> saveHave(String sid, HaveMap have) =>
      _write(_file(sid, 'have'), jsonEncode(have.toJson()));

  /// Swaps the full record for a small "finished" marker.
  Future<void> markComplete(ResumeMeta meta) async {
    await _write(_file(meta.sid, 'meta'), jsonEncode(meta.finished().toJson()));
    await _delete(_file(meta.sid, 'targets'));
    await _delete(_file(meta.sid, 'have'));
  }

  Future<ResumeMeta?> meta(String sid) async {
    try {
      return ResumeMeta.fromJson(jsonDecode(await File(_file(sid, 'meta')).readAsString()));
    } catch (_) {
      return null;
    }
  }

  /// Loads an unfinished receive whose file list matches [files].
  Future<ResumeState?> load(String sid, List<OfferFile> files) async {
    final m = await meta(sid);
    if (m == null || m.complete || m.count != files.length) return null;
    if (m.fingerprint != filesFingerprint(files)) return null;
    try {
      final targets = (jsonDecode(await File(_file(sid, 'targets')).readAsString()) as List).cast<String>();
      if (targets.length != files.length) return null;
      final sizes = [for (final f in files) f.size];
      final have = HaveMap.parse(jsonDecode(await File(_file(sid, 'have')).readAsString()), sizes);
      return ResumeState(m, targets, have);
    } catch (_) {
      return null;
    }
  }

  /// The newest unfinished receive of the same files from the same device,
  /// for an offer that arrives as a new session (the sender restarted).
  Future<ResumeState?> findMatch(String peerId, List<OfferFile> files) async {
    if (peerId.isEmpty) return null;
    final fp = filesFingerprint(files);
    ResumeMeta? best;
    for (final m in await _all()) {
      if (m.complete || m.peerId != peerId || m.fingerprint != fp || m.count != files.length) continue;
      if (best == null || m.created.isAfter(best.created)) best = m;
    }
    return best == null ? null : load(best.sid, files);
  }

  /// Forgets a receive. With [withParts], deletes its partial files too.
  Future<void> delete(String sid, {bool withParts = false}) async {
    if (withParts) await _deleteParts(sid);
    for (final ext in ['meta', 'targets', 'have']) {
      await _delete(_file(sid, ext));
    }
  }

  /// Drops expired records and their partial files.
  Future<void> prune({DateTime? now}) async {
    final at = now ?? DateTime.now();
    for (final m in await _all()) {
      final age = at.difference(m.created);
      if (age > (m.complete ? keepComplete : keepPartial)) {
        await delete(m.sid, withParts: !m.complete);
      }
    }
  }

  Future<void> _deleteParts(String sid) async {
    try {
      final targets = (jsonDecode(await File(_file(sid, 'targets')).readAsString()) as List).cast<String>();
      for (final t in targets) {
        await _delete('$t$partSuffix');
      }
    } catch (_) {}
  }

  Future<List<ResumeMeta>> _all() async {
    final out = <ResumeMeta>[];
    final d = Directory(dir);
    if (!await d.exists()) return out;
    await for (final e in d.list()) {
      if (e is! File || !e.path.endsWith('.meta')) continue;
      try {
        final m = ResumeMeta.fromJson(jsonDecode(await e.readAsString()));
        if (m != null) out.add(m);
      } catch (_) {}
    }
    return out;
  }

  static Future<void> _delete(String path) async {
    try {
      await File(path).delete();
    } catch (_) {}
  }
}
