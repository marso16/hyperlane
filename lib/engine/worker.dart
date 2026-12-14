import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../core/errors.dart';
import '../core/protocol.dart';
import '../core/receiver.dart';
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
  EngineWorker(this.emit, {this.tick = const Duration(milliseconds: 250)});

  final void Function(EngineEvent event) emit;

  /// How often progress snapshots go out.
  final Duration tick;

  TransferServer? _server;
  final _sends = <String, SendTask>{};
  final _receives = <String, ReceiveSession>{};
  final _pending = <String, Completer<ReceiveDecision>>{};
  final _tracks = <String, _Track>{};
  Timer? _ticker;

  void handle(EngineCommand c) {
    switch (c) {
      case StartServer(:final me, :final port):
        _startServer(me, port);
      case SetIdentity(:final me):
        _server?.me = me;
      case StartSend():
        _startSend(c);
      case AnswerOffer(:final id, :final saveDir):
        final waiting = _pending.remove(id);
        waiting?.complete(saveDir == null
            ? const ReceiveDecision.decline()
            : ReceiveDecision.accept(saveDir));
      case CancelTransfer(:final id):
        _sends[id]?.cancel();
        _receives[id]?.cancel('The receiver cancelled the transfer.');
        _pending.remove(id)?.complete(const ReceiveDecision.decline());
      case ShutdownEngine():
        shutdown();
    }
  }

  Future<void> shutdown() async {
    _ticker?.cancel();
    for (final s in _sends.values) {
      s.cancel();
    }
    for (final w in _pending.values) {
      w.complete(const ReceiveDecision.decline());
    }
    _pending.clear();
    await _server?.stop();
    _server = null;
  }

  // ------------------------------------------------------------- receiving

  Future<void> _startServer(PeerInfo me, int port) async {
    if (_server != null) {
      emit(ServerStarted(_server!.port!));
      return;
    }
    final server = TransferServer(me: me, onOffer: _onOffer, onSession: _onSession);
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
    _receives[id] = session;
    session.onChunk = track.add;
    emit(TransferRolling(id));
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
          e is TransferCancelled ? StopKind.cancelled : StopKind.failed,
          '$e',
        ));
      },
    ).whenComplete(() {
      _receives.remove(id);
      _tracks.remove(id);
    });
  }

  // --------------------------------------------------------------- sending

  Future<void> _startSend(StartSend c) async {
    final track = _track(c.id, [for (final i in c.items) i.size]);
    final task = SendTask(
      host: InternetAddress(c.host),
      port: c.port,
      items: c.items,
      me: c.me,
      streams: c.streams,
      onAccepted: () => emit(TransferRolling(c.id)),
      onChunk: track.add,
    );
    _sends[c.id] = task;
    try {
      final r = await task.run();
      _flush(c.id);
      emit(TransferCompleted(id: c.id, bytes: r.bytes, elapsed: r.elapsed, savedPaths: const []));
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
      _sends.remove(c.id);
      _tracks.remove(c.id);
    }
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
