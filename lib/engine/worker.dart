import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

import '../core/crypto/device_key.dart';
import '../core/byte_reader.dart';
import '../core/errors.dart';
import '../core/pairing.dart';
import '../core/protocol.dart';
import '../core/receiver.dart';
import '../core/resume.dart';
import '../core/secure_link.dart';
import '../core/sender.dart';
import 'messages.dart';

/// Entry point of the engine isolate. [ui] receives the engine's own
/// [SendPort] first, then [EngineEvent]s.
void engineMain(SendPort ui) {
  final inbox = ReceivePort();
  ui.send(inbox.sendPort);
  final worker = EngineWorker(ui.send);
  inbox.listen((message) async {
    if (message is ShutdownEngine) {
      await worker.shutdown();
      inbox.close();
      Isolate.exit();
    }
    if (message is EngineCommand) worker.handle(message);
  });
}

/// Runs the transfer server and all sends. Lives in the engine isolate, but
/// has no isolate code of its own, so tests can also run it directly.
class EngineWorker {
  EngineWorker(
    this.emit, {
    this.tick = const Duration(milliseconds: 250),
    this.retryDelays = defaultRetryDelays,
    this.heartbeat = Heartbeat.every,
    this.lostAfter = Heartbeat.lost,
  });

  final void Function(EngineEvent event) emit;

  /// How often progress snapshots go out.
  final Duration tick;

  /// Waits between reconnect attempts after a dropped connection. About a
  /// minute and a half in all; then the send waits for the user.
  final List<Duration> retryDelays;

  static const defaultRetryDelays = [
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
    Duration(seconds: 15),
    Duration(seconds: 15),
    Duration(seconds: 15),
    Duration(seconds: 15),
    Duration(seconds: 15),
  ];

  final Duration heartbeat;
  final Duration lostAfter;

  TransferServer? _server;
  final _sends = <String, _Outgoing>{};

  /// This device's key, from [StartServer].
  DeviceKey? _key;

  /// Only tests send before starting a server; they get a throwaway key.
  DeviceKey get _myKey => _key ??= DeviceKey.generate();

  /// [me] with this device's id: the one its key proves.
  PeerInfo _stamp(PeerInfo me) => PeerInfo(id: _myKey.id, name: me.name, os: me.os);

  /// Interrupted sends waiting for the user to resume or cancel.
  final _parked = <String, _Outgoing>{};
  final _receives = <String, ReceiveSession>{};
  final _pending = <String, Completer<ReceiveDecision>>{};
  final _tracks = <String, _Track>{};
  final _pairings = <String, Pairing>{};
  Timer? _ticker;

  void handle(EngineCommand c) {
    switch (c) {
      case StartServer(:final me, :final port, :final stateDir, :final key):
        if (key != null && _server == null) _key = key;
        _startServer(_stamp(me), port, stateDir);
      case SetIdentity(:final me):
        _server?.me = _stamp(me);
      case StartSend():
        _startSend(c);
      case ResumeSend(:final id, :final host, :final port):
        final out = _parked.remove(id);
        if (out == null) return;
        if (host != null) out.host = host;
        if (port != null) out.port = port;
        _sends[id] = out;
        emit(TransferReconnecting(id, 0));
        _runSend(out, resume: true);
      case RetargetSend(:final id, :final host, :final port):
        final out = _sends[id] ?? _parked[id];
        if (out == null || (out.host == host && out.port == port)) return;
        out
          ..host = host
          ..port = port;
        out.wake(); // try the new address now
      case DiscardTransfer(:final id):
        _server?.discard(id);
      case AnswerOffer(:final id, :final saveDir):
        final waiting = _pending.remove(id);
        waiting?.complete(saveDir == null
            ? const ReceiveDecision.decline()
            : ReceiveDecision.accept(saveDir));
      case CancelTransfer(:final id):
        final out = _sends[id];
        if (out != null) {
          out.cancelled = true;
          out.task?.cancel();
          out.wake();
        }
        final parked = _parked.remove(id);
        if (parked != null) {
          _forget(parked);
          emit(TransferStopped(id, StopKind.cancelled, 'Cancelled.'));
        }
        _receives[id]?.cancel('The receiver cancelled the transfer.');
        _pending.remove(id)?.complete(const ReceiveDecision.decline());
      case StartPair():
        _startPair(c);
      case AnswerPair(:final id, :final match):
        _pairings[id]?.answer(match);
      case ShutdownEngine():
        shutdown();
    }
  }

  Future<void> shutdown() async {
    _ticker?.cancel();
    for (final p in _pairings.values) {
      p.cancel();
    }
    for (final s in _sends.values) {
      s.cancelled = true;
      s.task?.cancel();
      s.wake();
    }
    _parked.clear();
    for (final w in _pending.values) {
      w.complete(const ReceiveDecision.decline());
    }
    _pending.clear();
    await _server?.stop();
    _server = null;
  }

  // ------------------------------------------------------------- receiving

  Future<void> _startServer(PeerInfo me, int port, String? stateDir) async {
    if (_server != null) {
      emit(ServerStarted(_server!.port!));
      return;
    }
    final server = TransferServer(
      me: me,
      key: _myKey,
      onOffer: _onOffer,
      onPair: _onPair,
      onSession: _onSession,
      store: stateDir == null ? null : ResumeStore(p.join(stateDir, 'resume')),
      heartbeat: heartbeat,
      lostAfter: lostAfter,
    );
    try {
      int bound;
      try {
        bound = await server.start(port: port);
      } on SocketException {
        // Another app (or a second Hyperlane) holds the usual port: take any
        // free one. Discovery announces the real port, so peers still connect.
        bound = await server.start(port: 0);
      }
      _server = server;
      emit(ServerStarted(bound));
    } catch (e) {
      emit(ServerFailed('$e'));
    }
  }

  Future<ReceiveDecision> _onOffer(IncomingOffer offer) {
    final waiting = Completer<ReceiveDecision>();
    _pending[offer.sessionId] = waiting;
    emit(OfferReceived(
      id: offer.sessionId,
      from: offer.from,
      files: offer.files,
      address: offer.address.address,
    ));
    offer.withdrawn.then((reason) {
      if (_pending.remove(offer.sessionId) != null) {
        emit(OfferWithdrawn(offer.sessionId, reason));
      }
    });
    return waiting.future;
  }

  void _onSession(ReceiveSession session) {
    final id = session.offer.sessionId;
    final track = _track(id, [for (final f in session.offer.files) f.size]);
    track.add(session.have.segments);
    _receives[id] = session;
    session.onChunk = track.add;
    emit(session.resumed
        ? TransferResumed(
            id: id,
            from: session.offer.from,
            files: session.offer.files,
            saveDir: session.saveDir,
          )
        : TransferRolling(id));
    session.result.then(
      (r) {
        _flush(id);
        emit(TransferCompleted(
          id: id,
          bytes: r.bytes,
          elapsed: r.elapsed,
          savedPaths: r.savedPaths,
        ));
      },
      onError: (Object e) {
        _flush(id);
        emit(TransferStopped(
          id,
          switch (e) {
            TransferCancelled() => StopKind.cancelled,
            TransferInterrupted() => StopKind.interrupted,
            _ => StopKind.failed,
          },
          '$e',
        ));
      },
    ).whenComplete(() {
      // A resumed session under the same id may already have taken over.
      if (_receives[id] == session) {
        _receives.remove(id);
        _tracks.remove(id);
      }
    });
  }

  // --------------------------------------------------------------- pairing

  Future<void> _startPair(StartPair c) async {
    final Pairing pairing;
    try {
      pairing = await Pairing.start(
        host: InternetAddress(c.host),
        port: c.port,
        me: _stamp(c.me),
        key: _myKey,
        expectId: c.expectId,
        expectName: c.peerName,
      );
    } on SocketException {
      emit(PairDone(
        id: c.id,
        paired: false,
        reason: 'Could not reach ${c.peerName ?? 'that device'}. Check that Hyperlane is open on it.',
      ));
      return;
    } catch (e) {
      emit(PairDone(id: c.id, paired: false, reason: e is TransferFailed ? e.reason : '$e'));
      return;
    }
    await _follow(c.id, pairing);
  }

  Future<void> _onPair(SecureSocket socket, ByteReader reader, Map<String, Object?> hello, String peerId) async {
    final server = _server;
    if (server == null) return;
    final pairing = await Pairing.respond(
      socket: socket,
      reader: reader,
      hello: hello,
      peerId: peerId,
      me: server.me,
    );
    await _follow(pairing.id, pairing);
  }

  Future<void> _follow(String id, Pairing pairing) async {
    _pairings[id] = pairing;
    emit(PairCode(id: id, peer: pairing.peer, code: pairing.code, incoming: pairing.incoming));
    final paired = await pairing.result;
    _pairings.remove(id);
    emit(PairDone(id: id, paired: paired, peer: pairing.peer, reason: pairing.reason));
  }

  // --------------------------------------------------------------- sending

  void _startSend(StartSend c) {
    final out = _Outgoing(c);
    _sends[c.id] = out;
    _runSend(out, resume: false);
  }

  /// Runs a send, reconnecting by itself after a dropped connection.
  Future<void> _runSend(_Outgoing out, {required bool resume}) async {
    final c = out.command;
    var again = resume;
    var attempt = 0;
    try {
      while (true) {
        final track = _track(c.id, [for (final i in c.items) i.size]);
        final task = SendTask(
          host: InternetAddress(out.host),
          port: out.port,
          items: c.items,
          me: _stamp(c.me),
          key: _myKey,
          expectId: c.expectId,
          peerName: c.peerName,
          streams: c.streams,
          sessionId: out.sessionId,
          resume: again,
          heartbeat: heartbeat,
          lostAfter: lostAfter,
          onAccepted: () {
            attempt = 0;
            emit(TransferRolling(c.id));
          },
          onHave: track.add,
          onChunk: track.add,
        );
        out.task = task;
        if (out.cancelled) task.cancel();
        try {
          final r = await task.run();
          _flush(c.id);
          emit(TransferCompleted(id: c.id, bytes: r.bytes, elapsed: r.elapsed, savedPaths: const []));
          return;
        } on TransferInterrupted catch (e) {
          _flush(c.id);
          if (out.cancelled) {
            _forget(out);
            emit(TransferStopped(c.id, StopKind.cancelled, 'Cancelled.'));
            return;
          }
          if (attempt >= retryDelays.length) {
            _parked[c.id] = out;
            emit(TransferStopped(
              c.id,
              StopKind.interrupted,
              '${task.accepted || again ? 'The connection dropped' : e.reason} and did not come back. '
              'What arrived is kept: resume once both devices are on the network again.',
            ));
            return;
          }
          emit(TransferReconnecting(c.id, attempt + 1));
          await out.sleep(retryDelays[attempt]);
          attempt++;
          if (out.cancelled) {
            _forget(out);
            emit(TransferStopped(c.id, StopKind.cancelled, 'Cancelled.'));
            return;
          }
          again = true;
        }
      }
    } on OfferDeclined catch (e) {
      emit(TransferStopped(c.id, StopKind.declined, '$e'));
    } on TransferCancelled catch (e) {
      _flush(c.id);
      emit(TransferStopped(c.id, StopKind.cancelled, '$e'));
    } on SocketException {
      _flush(c.id);
      emit(TransferStopped(
        c.id,
        StopKind.failed,
        'Could not reach the other device. Check that Hyperlane is open on it '
        'and that both are on the same network. If it is a Windows PC, look at '
        'Hyperlane there: it says when Windows Firewall is in the way.',
      ));
    } catch (e) {
      _flush(c.id);
      emit(TransferStopped(c.id, StopKind.failed, '$e'));
    } finally {
      if (_sends[c.id] == out) _sends.remove(c.id);
      if (!_parked.containsKey(c.id)) _tracks.remove(c.id);
    }
  }

  /// Tells the receiver, if it can be reached, to drop the partial files of
  /// a send the user gave up on.
  void _forget(_Outgoing out) {
    unawaited(() async {
      try {
        final link = await connectSecure(
          InternetAddress(out.host),
          out.port,
          expectId: out.command.expectId,
          timeout: const Duration(seconds: 3),
        );
        link.socket.add(encodeJsonFrame({
          't': 'forget',
          'sid': out.sessionId,
          'proof': proofFor(_myKey, link.peerCertDer),
        }));
        await link.socket.flush();
        link.socket.destroy();
      } catch (_) {}
    }());
  }

  // -------------------------------------------------------------- progress

  _Track _track(String id, List<int> sizes) {
    final t = _Track(sizes);
    _tracks[id] = t;
    _ticker ??= Timer.periodic(tick, (_) => _tick());
    return t;
  }

  void _tick() {
    for (final id in _tracks.keys) {
      _flush(id);
    }
    if (_tracks.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
    }
  }

  /// Sends a snapshot of [id] if anything changed since the last one.
  void _flush(String id) {
    final t = _tracks[id];
    if (t == null || !t.dirty) return;
    emit(t.snapshot(id));
  }
}

/// A send across reconnect attempts.
class _Outgoing {
  _Outgoing(this.command)
      : host = command.host,
        port = command.port,
        sessionId = isValidId(command.id) ? command.id : newId();

  final StartSend command;

  /// Stays the same across attempts, so the receiver recognises it.
  final String sessionId;
  String host;
  int port;
  SendTask? task;
  bool cancelled = false;
  Completer<void>? _nap;

  /// Waits [d], or less if [wake] is called.
  Future<void> sleep(Duration d) {
    final nap = _nap = Completer<void>();
    final t = Timer(d, () {
      if (!nap.isCompleted) nap.complete();
    });
    return nap.future.whenComplete(t.cancel);
  }

  void wake() {
    final nap = _nap;
    if (nap != null && !nap.isCompleted) nap.complete();
  }
}

/// Per-file byte counts of one transfer, kept inside the engine so the UI
/// only gets compact snapshots instead of an event per chunk.
class _Track {
  _Track(this.sizes) : done = List.filled(sizes.length, 0) {
    for (var i = 0; i < sizes.length; i++) {
      if (sizes[i] == 0) _finished.add(i);
    }
    dirty = _finished.isNotEmpty;
  }

  static const maxPartial = 32;

  final List<int> sizes;
  final List<int> done;
  final _finished = <int>[];
  final _partial = <int>{};
  int bytes = 0;
  bool dirty = false;

  void add(List<Segment> segments) {
    for (final s in segments) {
      final i = s.fileIndex;
      done[i] += s.length;
      bytes += s.length;
      if (done[i] >= sizes[i]) {
        _partial.remove(i);
        _finished.add(i);
      } else {
        _partial.add(i);
      }
    }
    dirty = true;
  }

  TransferProgress snapshot(String id) {
    final partial = <int, int>{};
    for (final i in _partial) {
      if (partial.length >= maxPartial) break;
      partial[i] = done[i];
    }
    final finished = List<int>.of(_finished);
    _finished.clear();
    dirty = false;
    return TransferProgress(
      id: id,
      bytes: bytes,
      finishedFiles: finished,
      partialFiles: partial,
    );
  }
}
