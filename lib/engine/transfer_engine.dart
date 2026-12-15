import 'dart:async';
import 'dart:isolate';

import '../core/crypto/device_key.dart';
import '../core/protocol.dart';
import 'messages.dart';
import 'worker.dart';

export 'messages.dart';

/// What the app needs from the transfer engine. The real one runs in a
/// background isolate; tests can supply their own.
abstract class EngineLink {
  Stream<EngineEvent> get events;
  void command(EngineCommand command);

  /// Starts the transfer server and returns the port it listens on.
  /// [stateDir] is where unfinished receives are kept for resuming; [key]
  /// is this device's key.
  Future<int> startServer(PeerInfo me, int port, {String? stateDir, DeviceKey? key});

  Future<void> dispose();
}

/// The transfer engine, running in its own isolate so that disk reads,
/// hashing and socket work never stall the UI.
///
/// The isolate is spawned on first use. Commands sent before it is ready are
/// queued.
class TransferEngine implements EngineLink {
  final _events = StreamController<EngineEvent>.broadcast();
  final _queue = <EngineCommand>[];
  SendPort? _port;
  ReceivePort? _inbox;
  Future<void>? _spawning;
  bool _disposed = false;

  @override
  Stream<EngineEvent> get events => _events.stream;

  Future<void> _ensure() => _spawning ??= _spawn();

  Future<void> _spawn() async {
    final inbox = ReceivePort();
    _inbox = inbox;
    final ready = Completer<SendPort>();
    inbox.listen((message) {
      if (message is SendPort) {
        ready.complete(message);
      } else if (message is EngineEvent && !_events.isClosed) {
        _events.add(message);
      }
    });
    await Isolate.spawn(engineMain, inbox.sendPort, debugName: 'hyperlane-engine');
    final port = await ready.future;
    _port = port;
    for (final c in _queue) {
      port.send(c);
    }
    _queue.clear();
  }

  @override
  void command(EngineCommand command) {
    if (_disposed) return;
    final port = _port;
    if (port != null) {
      port.send(command);
    } else {
      _queue.add(command);
      _ensure();
    }
  }

  @override
  Future<int> startServer(PeerInfo me, int port, {String? stateDir, DeviceKey? key}) async {
    final answer = events
        .firstWhere((e) => e is ServerStarted || e is ServerFailed)
        .timeout(const Duration(seconds: 20));
    command(StartServer(me, port, stateDir: stateDir, key: key));
    final e = await answer;
    if (e is ServerStarted) return e.port;
    throw StateError((e as ServerFailed).reason);
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _port?.send(const ShutdownEngine());
    // Give the engine a moment to tell peers it is going away.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    _inbox?.close();
    await _events.close();
  }
}
