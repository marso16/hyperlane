import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'byte_reader.dart';
import 'crypto/device_key.dart';
import 'errors.dart';
import 'file_names.dart';
import 'protocol.dart';
import 'resume.dart';
import 'secure_link.dart';

/// A transfer someone wants to send to this device.
class IncomingOffer {
  IncomingOffer({
    required this.sessionId,
    required this.from,
    required this.files,
    required this.address,
    required this.sessionKey,
  }) : totalBytes = files.fold(0, (s, f) => s + f.size);

  final String sessionId;

  /// Who sent it. Its id is proven: the offer is signed with that device's key.
  final PeerInfo from;

  /// Seals the data lanes of this session. Arrived inside TLS.
  final Uint8List sessionKey;
  final List<OfferFile> files;
  final InternetAddress address;
  final int totalBytes;

  final _withdrawn = Completer<String>();

  /// Completes with a reason if the sender cancels or disconnects before
  /// this device has answered, so the accept prompt can close itself.
  Future<String> get withdrawn => _withdrawn.future;
}

/// The local answer to an [IncomingOffer].
class ReceiveDecision {
  const ReceiveDecision.accept(String this.saveDir) : accepted = true;
  const ReceiveDecision.decline()
      : accepted = false,
        saveDir = null;

  final bool accepted;
  final String? saveDir;
}

class ReceiveResult {
  const ReceiveResult({
    required this.savedPaths,
    required this.bytes,
    required this.elapsed,
  });
  final List<String> savedPaths;
  final int bytes;
  final Duration elapsed;
}

typedef OfferHandler = Future<ReceiveDecision> Function(IncomingOffer offer);

/// Handles a `pair` greeting on a TLS connection from the device [peerId]
/// (proven by its signature). Owns the socket from then on.
typedef PairHandler = Future<void> Function(
  SecureSocket socket,
  ByteReader reader,
  Map<String, Object?> hello,
  String peerId,
);

/// How often each side says "still here" on the control connection while a
/// transfer runs, and how long a silence means the link is gone.
abstract final class Heartbeat {
  static const every = Duration(seconds: 5);
  static const lost = Duration(seconds: 20);
}

/// Listens for incoming transfers.
class TransferServer {
  TransferServer({
    required this.me,
    required this.key,
    required this.onOffer,
    this.onSession,
    this.onPair,
    this.store,
    this.heartbeat = Heartbeat.every,
    this.lostAfter = Heartbeat.lost,
  });

  /// Who this device says it is. Can change while running (device renamed).
  /// Its id is [key]'s.
  PeerInfo me;

  /// This device's key and certificate, for TLS.
  final DeviceKey key;

  /// Answers pairing requests. Without it they are refused.
  final PairHandler? onPair;

  late final SecurityContext _tls = serverContext(key);

  /// [me] with the id [key] proves, whatever [me] says.
  PeerInfo get _self => PeerInfo(id: key.id, name: me.name, os: me.os);

  /// Asked for every new incoming offer (usually shows the accept dialog).
  /// Not asked when a sender continues a transfer that was already accepted.
  final OfferHandler onOffer;

  /// Called once an offer is accepted and its files are ready, before any
  /// data arrives, so the caller can attach progress listeners.
  final void Function(ReceiveSession session)? onSession;

  /// Where unfinished receives are kept, so they can resume. Without it a
  /// dropped connection loses what arrived.
  final ResumeStore? store;

  final Duration heartbeat;
  final Duration lostAfter;

  ServerSocket? _server;
  final _sessions = <String, ReceiveSession>{};

  /// Lower-cased target paths of every running receive, so two transfers
  /// of `photo.jpg` into one folder never pick the same name.
  final _reserved = <String>{};

  /// Records still being written by sessions that ended. Read only once
  /// they are on disk, so a sender that reconnects at once is not treated
  /// as new.
  final _saves = <Future<void>>{};

  void _track(Future<void> save) {
    _saves.add(save);
    save.whenComplete(() => _saves.remove(save));
  }

  Future<void> _quiet() => Future.wait(_saves.toList());

  int? get port => _server?.port;

  /// Binds the listening socket and returns the actual port.
  Future<int> start({int port = Hl.transferPort, InternetAddress? address}) async {
    final server = await ServerSocket.bind(address ?? InternetAddress.anyIPv4, port);
    _server = server;
    server.listen(_handle, onError: (Object _) {});
    unawaited(store?.prune());
    return server.port;
  }

  Future<void> stop() async {
    await _server?.close();
    _server = null;
    for (final s in _sessions.values.toList()) {
      await s.interrupt('This device stopped receiving.');
    }
  }

  /// Drops an interrupted receive and its partial files.
  Future<void> discard(String sid) async {
    final live = _sessions[sid];
    if (live != null) {
      live.cancel('The receiver cancelled the transfer.');
      return;
    }
    await _quiet();
    await store?.delete(sid, withParts: true);
  }

  /// Every connection says what it is with its first byte: TLS for control
  /// connections, a lane hello for sealed data, or a 1.0 frame.
  Future<void> _handle(Socket raw) async {
    Socket socket = raw;
    // Write errors (a tick to a peer that vanished) arrive through `done`;
    // reads and flushes already end the session, so don't leave it unhandled.
    raw.done.ignore();
    try {
      final peeked = await Peeked.of(raw);
      switch (peeked.first) {
        case Peeked.tlsHandshake:
          final tls = socket = await peeked.secure(_tls).timeout(const Duration(seconds: 10));
          tls.done.ignore();
          await _handleSecure(tls);
        case FrameType.lane:
          final reader = ByteReader(peeked.input);
          final hello = await SealedLane.readHello(reader).timeout(const Duration(seconds: 10));
          final session = _sessions[hello.sid];
          final lane = session == null
              ? null
              : SealedLane.accept(hello.sid, session.offer.sessionKey, hello.nonce, hello.mac);
          if (session == null || lane == null) throw const ProtocolException('unknown session');
          await session._serveData(raw, reader, lane);
        case FrameType.json:
          await _answerOld(raw, ByteReader(peeked.input));
        default:
          throw const ProtocolException('unknown greeting');
      }
    } catch (_) {
      socket.destroy();
      raw.destroy();
    }
  }

  /// A Hyperlane 1.0 device: say who we are (it then asks the user to
  /// update), or refuse its offer with a reason it shows.
  Future<void> _answerOld(Socket socket, ByteReader reader) async {
    try {
      final hello = await readJsonFrame(reader).timeout(const Duration(seconds: 10));
      switch (hello['t']) {
        case 'ping':
          socket.add(encodeJsonFrame({'t': 'pong', 'v': Hl.protocolVersion, 'from': _self.toJson()}));
        case 'offer':
          socket.add(encodeJsonFrame({
            't': 'error',
            'why': '${me.name} runs a newer Hyperlane that encrypts every transfer. '
                'Update this app to send to it.',
          }));
      }
      await socket.flush();
    } finally {
      socket.destroy();
      await reader.cancel();
    }
  }

  Future<void> _handleSecure(SecureSocket socket) async {
    final reader = ByteReader(socket);
    final hello = await readJsonFrame(reader).timeout(const Duration(seconds: 10));
    switch (hello['t']) {
      case 'ping':
        // Connect-by-IP check: answer who we are, then hang up.
        socket.add(encodeJsonFrame({'t': 'pong', 'v': Hl.protocolVersion, 'from': _self.toJson()}));
        await socket.flush();
        socket.destroy();
      case 'offer':
        await _handleOffer(socket, reader, hello);
      case 'forget':
        // A sender gave up on an interrupted transfer.
        await _forget(hello);
        socket.destroy();
      case 'pair':
        final peerId = checkProof(hello['proof'], key.certDer);
        final handler = onPair;
        if (peerId == null || handler == null) throw const ProtocolException('pairing refused');
        await handler(socket, reader, hello, peerId);
      default:
        throw const ProtocolException('unknown greeting');
    }
  }

  Future<void> _forget(Map<String, Object?> msg) async {
    final sid = msg['sid'];
    final s = store;
    final from = checkProof(msg['proof'], key.certDer);
    if (!isValidId(sid) || s == null || from == null || _sessions.containsKey(sid)) return;
    await _quiet();
    final m = await s.meta(sid as String);
    if (m == null || m.complete || m.peerId != from) return;
    await s.delete(sid, withParts: true);
  }

  Future<void> _handleOffer(
    SecureSocket socket,
    ByteReader reader,
    Map<String, Object?> msg,
  ) async {
    if (msg['v'] != Hl.protocolVersion) {
      socket.add(encodeJsonFrame({
        't': 'error',
        'why': 'This device runs a different Hyperlane version. Update both apps.',
      }));
      await socket.flush();
      socket.destroy();
      return;
    }
    final sid = msg['sid'];
    if (!isValidId(sid)) throw const ProtocolException('bad session id');
    final rawFiles = msg['files'];
    if (rawFiles is! List || rawFiles.length > Hl.maxFiles) {
      throw const ProtocolException('bad file list');
    }
    final from = PeerInfo.fromJson(msg['from']);
    // The sender signed this offer for us: its id must be its key's.
    if (from.id.isEmpty || checkProof(msg['proof'], key.certDer) != from.id) {
      socket.add(encodeJsonFrame({
        't': 'error',
        'why': 'The offer was not signed by the device it names, so it was refused.',
      }));
      await socket.flush();
      socket.destroy();
      return;
    }
    final Uint8List sessionKey;
    try {
      sessionKey = base64.decode(msg['key'] as String);
      if (sessionKey.length != 32) throw const FormatException();
    } catch (_) {
      throw const ProtocolException('bad session key');
    }
    final files = rawFiles.map(OfferFile.fromJson).toList(growable: false);
    final wantsResume = msg['resume'] == true;
    final ticks = msg['tick'] == true;

    // The sender is continuing a session this side still thinks is running:
    // the old connection is dead, it just has not noticed yet.
    final old = _sessions[sid];
    if (old != null) {
      if (!wantsResume || old.offer.from.id != from.id) {
        throw const ProtocolException('bad session id');
      }
      await old.interrupt('The connection dropped.');
    }

    ResumeState? state;
    final s = store;
    await _quiet();
    if (wantsResume && s != null && from.id.isNotEmpty) {
      final m = await s.meta(sid as String);
      if (m != null && m.complete && m.peerId == from.id && m.fingerprint == filesFingerprint(files)) {
        // Everything arrived already; only the final "done" got lost.
        final all = HaveMap([for (final f in files) f.size]);
        for (var i = 0; i < files.length; i++) {
          all.files[i] = ByteRanges.full(files[i].size);
        }
        socket.add(encodeJsonFrame({'t': 'accept', 'have': all.toJson()}));
        socket.add(encodeJsonFrame({'t': 'done'}));
        await socket.flush();
        socket.destroy();
        return;
      }
      state = await s.load(sid, files);
      if (state != null && state.meta.peerId != from.id) state = null;
    }

    final offer = IncomingOffer(
      sessionId: sid as String,
      from: from,
      files: files,
      address: socket.remoteAddress,
      sessionKey: sessionKey,
    );
    final session = ReceiveSession._(this, offer, socket, ticks: ticks);
    _sessions[sid] = session;
    try {
      unawaited(session._watchControl(reader));
      if (state != null) {
        // Accepted before: carry on without asking again.
        session.resumed = true;
        await session._continue(state, adopt: false);
      } else {
        final decision = await Future.any([
          onOffer(offer),
          offer.withdrawn.then((_) => const ReceiveDecision.decline()),
        ]);
        if (session._finished) return; // sender gave up while we were deciding
        if (!decision.accepted) {
          session._finished = true;
          socket.add(encodeJsonFrame({'t': 'decline'}));
          await socket.flush();
          return;
        }
        // The same files from the same device were cut off earlier (the
        // sender's app restarted, say): pick up those partial files.
        final match = await s?.findMatch(from.id, files);
        final root = p.normalize(p.absolute(decision.saveDir!));
        if (match != null && match.targets.every((t) => isInside(root, t))) {
          await session._continue(match, adopt: true);
        } else {
          await session._prepare(root);
        }
      }
      onSession?.call(session);
      socket.add(encodeJsonFrame({
        't': 'accept',
        'tick': true,
        if (session.have.bytes > 0) 'have': session.have.toJson(),
      }));
      await socket.flush();
      session._startRolling();
      await session._checkComplete();
      await session.result.catchError((_) => const ReceiveResult(
            savedPaths: [],
            bytes: 0,
            elapsed: Duration.zero,
          ));
    } catch (e) {
      session._abort(diskFullMessage(e) ?? e.toString(), notifySender: true);
    } finally {
      if (_sessions[sid] == session) _sessions.remove(sid);
      session._release();
      socket.destroy();
    }
  }
}

enum _End { cancelled, failed, interrupted }

/// One accepted incoming transfer.
class ReceiveSession {
  ReceiveSession._(this._server, this.offer, this._control, {required this.ticks}) {
    _done.future.ignore(); // listeners are optional
  }

  final TransferServer _server;
  final IncomingOffer offer;
  final Socket _control;

  /// The sender says "still here" every few seconds once data flows.
  final bool ticks;

  final _clock = Stopwatch();
  final _done = Completer<ReceiveResult>();
  final _completedJobs = <int>{};
  final _dataSockets = <Socket>{};
  final _reservedHere = <String>[];
  late final List<_FileSink> _sinks;
  late final List<int> _sizes;
  late HaveMap have = HaveMap([for (final f in offer.files) f.size]);
  ResumeMeta? _meta;
  int _received = 0;
  bool _finished = false;
  bool _prepared = false;
  bool _haveDirty = false;
  Timer? _timer;
  DateTime _lastHeard = DateTime.now();

  /// Chunks being written right now, and who waits for them to finish.
  int _writing = 0;
  Completer<void>? _drained;
  Future<void> _saving = Future.value();

  void _setSaving(Future<void> next) {
    _saving = next;
    _server._track(next);
  }

  /// True when this continues a transfer accepted earlier, without asking.
  bool resumed = false;

  /// The folder the files go to.
  String? saveDir;

  /// Called with the file ranges of each verified, written chunk.
  void Function(List<Segment> segments)? onChunk;

  int get received => _received;
  int get total => offer.totalBytes;

  /// Completes with the saved paths, or fails with [TransferCancelled],
  /// [TransferFailed] or [TransferInterrupted].
  Future<ReceiveResult> get result => _done.future;

  /// Stops the transfer and deletes partial files.
  void cancel([String reason = 'Cancelled']) =>
      _abort(reason, notifySender: true, end: _End.cancelled);

  /// Stops the transfer but keeps what arrived, so the sender can continue
  /// it later. Completes once the resume record is saved.
  Future<void> interrupt(String reason) {
    _abort(reason, end: _End.interrupted);
    return _saving;
  }

  // ------------------------------------------------------------- preparing

  Future<void> _prepare(String root) async {
    await Directory(root).create(recursive: true);
    final targets = <String>[];
    for (final f in offer.files) {
      final target = uniquePath(root, sanitizeRelativePath(f.path), taken: _server._reserved);
      _reservedHere.add(target.toLowerCase());
      if (!isInside(root, target)) throw TransferFailed('Unsafe path: ${f.path}');
      await Directory(p.dirname(target)).create(recursive: true);
      targets.add(target);
    }
    saveDir = root;
    await _open(targets, root);
  }

  /// Continues from saved state: the same session ([adopt] false), or an
  /// older session of the same files ([adopt] true).
  Future<void> _continue(ResumeState state, {required bool adopt}) async {
    have = state.have;
    for (var i = 0; i < offer.files.length; i++) {
      final size = offer.files[i].size;
      final ranges = have.files[i];
      if (ranges.coversAll(size) || ranges.isEmpty) continue;
      // Trust the record only as far as the partial file really reaches.
      final part = File('${state.targets[i]}${ResumeStore.partSuffix}');
      final reach = ranges.toList().last;
      if (!await part.exists() || await part.length() < reach) have.files[i] = ByteRanges();
    }
    for (final t in state.targets) {
      final key = t.toLowerCase();
      if (_server._reserved.add(key)) _reservedHere.add(key);
    }
    final dir = state.meta.saveDir.isNotEmpty
        ? state.meta.saveDir
        : (state.targets.isEmpty ? '' : p.dirname(state.targets.first));
    saveDir = dir;
    if (adopt) await _server.store?.delete(state.meta.sid);
    await _open(state.targets, dir);
  }

  Future<void> _open(List<String> targets, String dir) async {
    _sizes = [for (final f in offer.files) f.size];
    _sinks = [
      for (var i = 0; i < targets.length; i++)
        _FileSink(targets[i], _sizes[i], written: have.files[i].covered),
    ];
    for (final sink in _sinks) {
      await sink.prepare();
    }
    _received = have.bytes;
    _meta = ResumeMeta(
      sid: offer.sessionId,
      peerId: offer.from.id,
      fingerprint: filesFingerprint(offer.files),
      count: offer.files.length,
      created: DateTime.now(),
      saveDir: dir,
    );
    final store = _server.store;
    if (store != null && offer.from.id.isNotEmpty) await store.create(_meta!, targets, have);
    _prepared = true;
    _clock.start();
  }

  void _startRolling() {
    if (_finished) return;
    _lastHeard = DateTime.now();
    _timer = Timer.periodic(_server.heartbeat, (_) {
      if (_finished) return;
      if (ticks) {
        try {
          _control.add(encodeJsonFrame({'t': 'tick'}));
        } catch (_) {}
        if (DateTime.now().difference(_lastHeard) > _server.lostAfter) {
          _abort('The connection to ${offer.from.name} dropped.', end: _End.interrupted);
          return;
        }
      }
      if (_haveDirty) _save();
    });
  }

  void _save() {
    final store = _server.store;
    final meta = _meta;
    if (store == null || meta == null || offer.from.id.isEmpty) return;
    _haveDirty = false;
    _setSaving(_saving.then((_) => store.saveHave(meta.sid, have)).catchError((Object _) {}));
  }

  void _release() {
    _server._reserved.removeAll(_reservedHere);
    _reservedHere.clear();
  }

  // ------------------------------------------------------------ receiving

  Future<void> _watchControl(ByteReader reader) async {
    try {
      while (true) {
        final m = await readJsonFrame(reader);
        _lastHeard = DateTime.now();
        if (m['t'] == 'cancel') {
          _abort('The sender cancelled the transfer.', end: _End.cancelled);
          return;
        }
      }
    } catch (_) {
      _abort(
        _prepared ? 'The connection to ${offer.from.name} dropped.' : 'The sender disconnected.',
        end: _End.interrupted,
      );
    }
  }

  Future<void> _serveData(Socket socket, ByteReader reader, SealedLane lane) async {
    if (_finished || !_prepared) throw const ProtocolException('session closed');
    _dataSockets.add(socket);
    var buf = Uint8List(0);
    final tag = Uint8List(SealedLane.tag);
    try {
      while (!_finished) {
        final h = await readFrameHeader(reader);
        if (h.type != FrameType.chunk) throw const ProtocolException('expected chunk');
        final ch = await readChunkHeader(reader, h.length, _sizes, extra: SealedLane.tag);
        if (buf.length < ch.dataLength) buf = Uint8List(ch.dataLength);
        await reader.readInto(buf, 0, ch.dataLength);
        await reader.readInto(tag, 0, SealedLane.tag);

        // Damaged on the way, or not from the sender: ask for it again.
        if (!await lane.unseal(ch, buf, tag)) {
          socket.add(encodeAck(ch.jobId, AckStatus.badChecksum));
          continue;
        }
        if (_completedJobs.add(ch.jobId)) {
          _writing++;
          try {
            var o = 0;
            for (final s in ch.segments) {
              await _sinks[s.fileIndex].write(s.offset, buf, o, s.length);
              o += s.length;
            }
            // Recorded only once written, so a saved record never claims
            // bytes that are not on disk.
            for (final s in ch.segments) {
              have.files[s.fileIndex].add(s.offset, s.length);
            }
            _haveDirty = true;
            _received += ch.dataLength;
          } finally {
            _writing--;
            if (_writing == 0) _drained?.complete();
          }
          onChunk?.call(ch.segments);
        }
        socket.add(encodeAck(ch.jobId, AckStatus.ok));
        await _checkComplete();
      }
    } on ConnectionClosed {
      // The sender closes data connections when its queue is empty.
    } on SocketException {
      _abort('The connection to ${offer.from.name} dropped.', end: _End.interrupted);
    } on FileSystemException catch (e) {
      _abort(diskFullMessage(e) ?? 'Could not save a file: ${e.message} (${e.path})', notifySender: true);
    } catch (e) {
      _abort('Receive failed: $e', notifySender: true);
    } finally {
      _dataSockets.remove(socket);
      socket.destroy();
    }
  }

  Future<void> _checkComplete() async {
    if (_finished || !_prepared || _received < total) return;
    if (_sinks.any((s) => !s.done)) return;
    _finished = true;
    _timer?.cancel();
    _clock.stop();
    _release();
    final store = _server.store;
    final meta = _meta;
    if (store != null && meta != null && offer.from.id.isNotEmpty) {
      // Marked before saying "done", so a sender that misses the "done"
      // and comes back is told it is finished instead of asked again.
      _setSaving(_saving.then((_) => store.markComplete(meta)).catchError((Object _) {}));
      await _saving;
    }
    try {
      _control.add(encodeJsonFrame({'t': 'done'}));
      await _control.flush();
    } catch (_) {
      // The files are saved either way.
    }
    _done.complete(ReceiveResult(
      savedPaths: [for (final s in _sinks) s.finalPath],
      bytes: _received,
      elapsed: _clock.elapsed,
    ));
  }

  void _abort(String reason, {bool notifySender = false, _End end = _End.failed}) {
    if (_finished) return;
    _finished = true;
    _timer?.cancel();
    _release();
    if (!offer._withdrawn.isCompleted) offer._withdrawn.complete(reason);
    // Without a record there is nothing to resume from.
    final keep = end == _End.interrupted && _prepared && _server.store != null && offer.from.id.isNotEmpty;
    if (end == _End.interrupted && !keep) end = _End.failed;
    if (notifySender) {
      try {
        _control.add(encodeJsonFrame({'t': 'cancel', 'why': reason}));
      } catch (_) {}
    }
    for (final s in _dataSockets) {
      s.destroy();
    }
    if (_prepared) {
      if (keep) {
        for (final s in _sinks) {
          unawaited(s.close());
        }
        // Save once the chunk being written (if any) is on disk.
        final drained = _writing == 0 ? Future<void>.value() : (_drained = Completer<void>()).future;
        _setSaving(_saving.then((_) => drained));
        _save();
      } else {
        for (final s in _sinks) {
          unawaited(s.discard());
        }
        final store = _server.store;
        if (store != null) {
          _setSaving(_saving.then((_) => store.delete(offer.sessionId)).catchError((Object _) {}));
        }
      }
    }
    // Let the cancel frame go out before the control socket is torn down.
    Future<void>.delayed(const Duration(milliseconds: 200), _control.destroy);
    _done.completeError(switch (end) {
      _End.cancelled => TransferCancelled(reason),
      _End.interrupted => TransferInterrupted(reason),
      _ => TransferFailed(reason),
    });
  }
}

/// Writes one incoming file. Writes are serialized through a single handle,
/// so parallel connections never fight over the same file (Windows locks).
class _FileSink {
  // ignore: prefer_initializing_formals
  _FileSink(this.finalPath, this.size, {int written = 0}) : _written = written;

  String finalPath;
  final int size;
  int _written;
  RandomAccessFile? _raf;
  Future<void> _tail = Future.value();
  bool done = false;
  bool _closed = false;

  String get partPath => '$finalPath${ResumeStore.partSuffix}';

  Future<void> _serial(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> prepare() async {
    if (size == 0) {
      final f = File(finalPath);
      if (!await f.exists()) await f.create();
      done = true;
    } else if (_written >= size) {
      done = true; // finished in an earlier run
    }
  }

  Future<void> write(int offset, Uint8List buf, int start, int length) {
    return _serial(() async {
      // Closed for a resume: refuse, so nothing is recorded that was not written.
      if (_closed) throw const FileSystemException('closed for resume');
      // FileMode.append opens read/write without truncating; setPosition then
      // allows writing at any offset, so chunks may arrive in any order.
      final raf = _raf ??= await File(partPath).open(mode: FileMode.append);
      await raf.setPosition(offset);
      await raf.writeFrom(buf, start, start + length);
      _written += length;
      if (_written >= size) {
        await raf.close();
        _raf = null;
        _finish();
      }
    });
  }

  /// Synchronous on purpose: no other receive in this isolate can slip in
  /// between the name check and the rename.
  void _finish() {
    var target = finalPath;
    if (FileSystemEntity.typeSync(target) != FileSystemEntityType.notFound) {
      // Something appeared with this name while we were receiving.
      target = uniquePath(p.dirname(target), [p.basename(target)]);
    }
    File(partPath).renameSync(target);
    finalPath = target;
    done = true;
  }

  /// Closes the file and keeps the partial data.
  Future<void> close() {
    _closed = true;
    return _serial(() async {
      await _raf?.close();
      _raf = null;
    });
  }

  Future<void> discard() {
    return _serial(() async {
      await _raf?.close();
      _raf = null;
      if (!done) {
        try {
          await File(partPath).delete();
        } catch (_) {}
      }
    });
  }
}
