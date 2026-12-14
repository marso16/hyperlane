import 'dart:async';
import 'dart:collection';
import 'dart:math' as math;
import 'dart:typed_data';

/// The connection closed before the expected bytes arrived.
class ConnectionClosed implements Exception {
  const ConnectionClosed();
  @override
  String toString() => 'ConnectionClosed';
}

/// Reads exact byte counts from a socket stream.
///
/// Incoming data is queued without copying. When more than [highWater] bytes
/// are waiting, the socket is paused so a slow disk never makes memory grow
/// without bound; it resumes once the consumer catches up.
class ByteReader {
  ByteReader(Stream<Uint8List> source, {this.highWater = 32 * 1024 * 1024}) {
    _sub = source.listen(
      _onData,
      onError: _onError,
      onDone: _onDone,
      cancelOnError: true,
    );
  }

  final int highWater;
  late final StreamSubscription<Uint8List> _sub;
  final _queue = ListQueue<Uint8List>();
  int _head = 0;
  int _available = 0;
  bool _done = false;
  Object? _error;
  StackTrace? _stack;
  Completer<void>? _waiter;

  int get available => _available;

  void _onData(Uint8List data) {
    if (data.isEmpty) return;
    _queue.add(data);
    _available += data.length;
    if (_available >= highWater && !_sub.isPaused) _sub.pause();
    _wake();
  }

  void _onError(Object e, StackTrace st) {
    _error = e;
    _stack = st;
    _done = true;
    _wake();
  }

  void _onDone() {
    _done = true;
    _wake();
  }

  void _wake() {
    final w = _waiter;
    _waiter = null;
    w?.complete();
  }

  Future<void> _fill(int n) async {
    while (_available < n) {
      if (_error != null) Error.throwWithStackTrace(_error!, _stack!);
      if (_done) throw const ConnectionClosed();
      if (_sub.isPaused) _sub.resume();
      final w = _waiter = Completer<void>();
      await w.future;
    }
  }

  int _copy(Uint8List dst, int dstOffset, int n) {
    var copied = 0;
    while (copied < n && _queue.isNotEmpty) {
      final first = _queue.first;
      final take = math.min(n - copied, first.length - _head);
      dst.setRange(dstOffset + copied, dstOffset + copied + take, first, _head);
      copied += take;
      _head += take;
      if (_head == first.length) {
        _queue.removeFirst();
        _head = 0;
      }
    }
    _available -= copied;
    if (_sub.isPaused && _available < highWater ~/ 2) _sub.resume();
    return copied;
  }

  /// Reads exactly [n] bytes into a new buffer.
  Future<Uint8List> read(int n) async {
    await _fill(n);
    final out = Uint8List(n);
    _copy(out, 0, n);
    return out;
  }

  /// Reads exactly [n] bytes into [dst] at [offset], without needing the
  /// whole range to be buffered at once.
  Future<void> readInto(Uint8List dst, int offset, int n) async {
    var done = 0;
    while (done < n) {
      await _fill(1);
      done += _copy(dst, offset + done, n - done);
    }
  }

  Future<void> cancel() => _sub.cancel();
}
