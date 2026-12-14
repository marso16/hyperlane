import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'byte_reader.dart';
import 'errors.dart';
import 'file_names.dart';
import 'protocol.dart';
import 'xxh64.dart';

/// A transfer someone wants to send to this device.
class IncomingOffer {
  IncomingOffer({
    required this.sessionId,
    required this.from,
    required this.files,
    required this.address,
  }) : totalBytes = files.fold(0, (s, f) => s + f.size);

  final String sessionId;
  final PeerInfo from;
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

/// Listens for incoming transfers.
class TransferServer {
  TransferServer({required this.me, required this.onOffer, this.onSession});

  /// Who this device says it is. Can change while running (device renamed).
  PeerInfo me;

  /// Asked for every incoming offer (usually shows the accept dialog).
  final OfferHandler onOffer;

  /// Called once an offer is accepted, before any file is created, so the
  /// caller can attach progress listeners.
  final void Function(ReceiveSession session)? onSession;

  ServerSocket? _server;
  final _sessions = <String, ReceiveSession>{};

  int? get port => _server?.port;

  /// Binds the listening socket and returns the actual port.
  Future<int> start({int port = Hl.transferPort, InternetAddress? address}) async {
    final server = await ServerSocket.bind(address ?? InternetAddress.anyIPv4, port);
    _server = server;
    server.listen(_handle, onError: (Object _) {});
    return server.port;
  }

  Future<void> stop() async {
    await _server?.close();
    _server = null;
    for (final s in _sessions.values.toList()) {
      s.cancel('Receiver stopped');
    }
  }

  Future<void> _handle(Socket socket) async {
    final reader = ByteReader(socket);
    try {
      final hello = await readJsonFrame(reader).timeout(const Duration(seconds: 10));
      switch (hello['t']) {
        case 'offer':
          await _handleOffer(socket, reader, hello);
        case 'ping':
          // Connect-by-IP check: answer who we are, then hang up.
          socket.add(encodeJsonFrame({
            't': 'pong',
            'v': Hl.protocolVersion,
            'from': me.toJson(),
          }));
          await socket.flush();
          socket.destroy();
        case 'data':
          final session = _sessions[hello['sid']];
          if (session == null) throw const ProtocolException('unknown session');
          await session._serveData(socket, reader);
        default:
          throw const ProtocolException('unknown greeting');
      }
    } catch (_) {
      socket.destroy();
    }
  }

  Future<void> _handleOffer(
    Socket socket,
    ByteReader reader,
    Map<String, Object?> msg,
  ) async {
    socket.setOption(SocketOption.tcpNoDelay, true);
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
    if (!isValidId(sid) || _sessions.containsKey(sid)) {
      throw const ProtocolException('bad session id');
    }
    final rawFiles = msg['files'];
    if (rawFiles is! List || rawFiles.length > Hl.maxFiles) {
      throw const ProtocolException('bad file list');
    }
    final offer = IncomingOffer(
      sessionId: sid as String,
      from: PeerInfo.fromJson(msg['from']),
      files: rawFiles.map(OfferFile.fromJson).toList(growable: false),
      address: socket.remoteAddress,
    );

    final session = ReceiveSession._(offer, socket);
    _sessions[sid] = session;
    try {
      unawaited(session._watchControl(reader));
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
      onSession?.call(session);
      await session._prepare(decision.saveDir!);
      socket.add(encodeJsonFrame({'t': 'accept'}));
      await socket.flush();
      await session._checkComplete();
      await session.result.catchError((_) => const ReceiveResult(
            savedPaths: [],
            bytes: 0,
            elapsed: Duration.zero,
          ));
    } catch (e) {
      session._abort(e.toString(), notifySender: true);
    } finally {
      _sessions.remove(sid);
      socket.destroy();
    }
  }
}

/// One accepted incoming transfer.
class ReceiveSession {
  ReceiveSession._(this.offer, this._control) {
    _done.future.ignore(); // listeners are optional
  }

  final IncomingOffer offer;
  final Socket _control;
  final _clock = Stopwatch();
  final _done = Completer<ReceiveResult>();
  final _completedJobs = <int>{};
  final _dataSockets = <Socket>{};
  late final List<_FileSink> _sinks;
  late final List<int> _sizes;
  int _received = 0;
  bool _finished = false;

  /// Called with the running byte count after each verified chunk.
  void Function(int received)? onProgress;

  /// Called with the file ranges of each verified, written chunk.
  void Function(List<Segment> segments)? onChunk;

  int get received => _received;
  int get total => offer.totalBytes;

  /// Completes with the saved paths, or fails with [TransferCancelled] or
  /// [TransferFailed].
  Future<ReceiveResult> get result => _done.future;

  /// Stops the transfer and deletes partial files.
  void cancel([String reason = 'Cancelled']) =>
      _abort(reason, notifySender: true, failed: false);

  Future<void> _prepare(String saveDir) async {
    final root = p.normalize(p.absolute(saveDir));
    await Directory(root).create(recursive: true);
    final taken = <String>{};
    final sinks = <_FileSink>[];
    for (final f in offer.files) {
      final target = uniquePath(root, sanitizeRelativePath(f.path), taken: taken);
      if (!isInside(root, target)) throw TransferFailed('Unsafe path: ${f.path}');
      await Directory(p.dirname(target)).create(recursive: true);
      final sink = _FileSink(target, f.size);
      await sink.prepare();
      sinks.add(sink);
    }
    _sinks = sinks;
    _sizes = offer.files.map((f) => f.size).toList(growable: false);
    _clock.start();
  }

  Future<void> _watchControl(ByteReader reader) async {
    try {
      while (true) {
        final m = await readJsonFrame(reader);
        if (m['t'] == 'cancel') {
          _abort('The sender cancelled the transfer.', failed: false);
          return;
        }
      }
    } catch (_) {
      _abort('The sender disconnected.');
    }
  }

  Future<void> _serveData(Socket socket, ByteReader reader) async {
    if (_finished) throw const ProtocolException('session closed');
    _dataSockets.add(socket);
    var buf = Uint8List(0);
    try {
      while (!_finished) {
        final h = await readFrameHeader(reader);
        if (h.type != FrameType.chunk) throw const ProtocolException('expected chunk');
        final ch = await readChunkHeader(reader, h.length, _sizes);
        if (buf.length < ch.dataLength) buf = Uint8List(ch.dataLength);
        await reader.readInto(buf, 0, ch.dataLength);

        if (Xxh64.hash(buf, 0, ch.dataLength) != ch.hash) {
          socket.add(encodeAck(ch.jobId, AckStatus.badChecksum));
          continue;
        }
        if (_completedJobs.add(ch.jobId)) {
          var o = 0;
          for (final s in ch.segments) {
            await _sinks[s.fileIndex].write(s.offset, buf, o, s.length);
            o += s.length;
          }
          _received += ch.dataLength;
          onProgress?.call(_received);
          onChunk?.call(ch.segments);
        }
        socket.add(encodeAck(ch.jobId, AckStatus.ok));
        await _checkComplete();
      }
    } on ConnectionClosed {
      // The sender closes data connections when its queue is empty.
    } catch (e) {
      _abort('Receive failed: $e', notifySender: true);
    } finally {
      _dataSockets.remove(socket);
      socket.destroy();
    }
  }

  Future<void> _checkComplete() async {
    if (_finished || _received < total) return;
    if (_sinks.any((s) => !s.done)) return;
    _finished = true;
    _clock.stop();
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

  void _abort(String reason, {bool notifySender = false, bool failed = true}) {
    if (_finished) return;
    _finished = true;
    if (!offer._withdrawn.isCompleted) offer._withdrawn.complete(reason);
    if (notifySender) {
      try {
        _control.add(encodeJsonFrame({'t': 'cancel', 'why': reason}));
      } catch (_) {}
    }
    for (final s in _dataSockets) {
      s.destroy();
    }
    if (_clock.isRunning) {
      for (final s in _sinks) {
        unawaited(s.discard());
      }
    }
    // Let the cancel frame go out before the control socket is torn down.
    Future<void>.delayed(const Duration(milliseconds: 200), _control.destroy);
    _done.completeError(
      failed ? TransferFailed(reason) : TransferCancelled(reason),
    );
  }
}

/// Writes one incoming file. Writes are serialized through a single handle,
/// so parallel connections never fight over the same file (Windows locks).
class _FileSink {
  _FileSink(this.finalPath, this.size);

  String finalPath;
  final int size;
  int _written = 0;
  RandomAccessFile? _raf;
  Future<void> _tail = Future.value();
  bool done = false;

  String get partPath => '$finalPath.hlpart';

  Future<void> _serial(Future<void> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.catchError((Object _) {});
    return next;
  }

  Future<void> prepare() async {
    if (size == 0) {
      await File(finalPath).create();
      done = true;
      return;
    }
    final stale = File(partPath);
    if (await stale.exists()) await stale.delete();
  }

  Future<void> write(int offset, Uint8List buf, int start, int length) {
    return _serial(() async {
      // FileMode.append opens read/write without truncating; setPosition then
      // allows writing at any offset, so chunks may arrive in any order.
      final raf = _raf ??= await File(partPath).open(mode: FileMode.append);
      await raf.setPosition(offset);
      await raf.writeFrom(buf, start, start + length);
      _written += length;
      if (_written >= size) {
        await raf.close();
        _raf = null;
        await _finish();
      }
    });
  }

  Future<void> _finish() async {
    var target = finalPath;
    if (FileSystemEntity.typeSync(target) != FileSystemEntityType.notFound) {
      // Something appeared with this name while we were receiving.
      target = uniquePath(p.dirname(target), [p.basename(target)]);
    }
    await File(partPath).rename(target);
    finalPath = target;
    done = true;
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
