import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'dart:convert';

import 'byte_reader.dart';
import 'crypto/device_key.dart';
import 'errors.dart';
import 'planner.dart';
import 'protocol.dart';
import 'receiver.dart' show Heartbeat;
import 'resume.dart';
import 'secure_link.dart';

/// A local file to send, and the relative path the receiver should use.
class SendItem {
  const SendItem({
    required this.path,
    required this.relativePath,
    required this.size,
    this.isText = false,
  });

  final String path;
  final String relativePath;
  final int size;

  /// When true, the content is plain text (clipboard or note) and the
  /// receiver should offer to put it in the clipboard instead of saving it.
  final bool isText;

  static Future<SendItem> fromFile(String path, {String? relativePath}) async {
    return SendItem(
      path: path,
      relativePath: relativePath ?? p.basename(path),
      size: await File(path).length(),
    );
  }

  /// Creates a text item from a string. The text is written to a temporary
  /// file that the engine reads; the file is deleted after the transfer.
  static Future<SendItem> fromText(String text, String name) async {
    final dir = Directory.systemTemp.createTempSync('hyperlane-text-');
    final file = File(p.join(dir.path, name));
    await file.writeAsString(text);
    return SendItem(
      path: file.path,
      relativePath: name,
      size: text.length,
      isText: true,
    );
  }
}

class SendResult {
  const SendResult({required this.bytes, required this.elapsed});
  final int bytes;
  final Duration elapsed;
}

/// Sends a set of files to one receiver.
///
/// Flow: open the control connection (TLS) and send the offer, wait for the
/// receiver to accept, then run [streams] sealed data connections that each
/// pull jobs from a shared queue until it is empty, and finally wait for
/// `done`.
class SendTask {
  SendTask({
    required this.host,
    required this.port,
    required this.items,
    required this.me,
    required this.key,
    this.expectId,
    this.peerName,
    this.streams = Hl.defaultStreams,
    this.chunkSize = Hl.chunkSize,
    this.onAccepted,
    this.onProgress,
    this.onChunk,
    this.onHave,
    String? sessionId,
    this.resume = false,
    this.heartbeat = Heartbeat.every,
    this.lostAfter = Heartbeat.lost,
  })  : total = items.fold(0, (s, i) => s + i.size),
        sessionId = sessionId ?? newId();

  final InternetAddress host;
  final int port;
  final List<SendItem> items;
  final PeerInfo me;

  /// This device's key: signs the offer.
  final DeviceKey key;

  /// The receiver's id, when known: a device with another key is refused.
  final String? expectId;

  /// The receiver's name, for messages.
  final String? peerName;
  final int streams;
  final int chunkSize;
  final int total;

  /// The receiver accepted; data is about to flow.
  final void Function()? onAccepted;

  /// Running count of bytes the receiver has verified and saved.
  final void Function(int sent, int total)? onProgress;

  /// The file ranges of each chunk the receiver has confirmed.
  final void Function(List<Segment> segments)? onChunk;

  /// What the receiver already had when it accepted (a resumed transfer).
  final void Function(List<Segment> segments)? onHave;

  final String sessionId;

  /// This continues [sessionId] after a dropped connection: the receiver
  /// takes it without asking again, and a failure to connect counts as
  /// still interrupted.
  final bool resume;

  final Duration heartbeat;
  final Duration lostAfter;

  /// Test hook: job ids whose first attempt is sent with a wrong checksum, to
  /// exercise the retry path.
  final Set<int> debugCorruptOnce = {};

  final _sockets = <Socket>{};
  Socket? _control;

  /// Fresh for every run; only the receiver of this offer learns it.
  final Uint8List _sessionKey = randomBytes(32);
  int _sent = 0;
  bool _cancelled = false;
  bool _accepted = false;
  Map<String, Object?>? _remoteEnd;

  int get sent => _sent;

  /// The receiver accepted in this run.
  bool get accepted => _accepted;

  /// Stops the transfer. [run] then throws [TransferCancelled].
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    try {
      _control?.add(encodeJsonFrame({'t': 'cancel', 'why': 'Cancelled by sender'}));
    } catch (_) {}
    for (final s in _sockets) {
      s.destroy();
    }
    Future<void>.delayed(const Duration(milliseconds: 200), () => _control?.destroy());
  }

  Future<SendResult> run() async {
    final clock = Stopwatch()..start();
    final SecureLink link;
    try {
      if (_cancelled) throw const TransferCancelled('Cancelled.');
      link = await connectSecure(host, port, expectId: expectId, expectName: peerName);
      if (_cancelled) {
        link.socket.destroy();
        throw const TransferCancelled('Cancelled.');
      }
    } on SocketException {
      if (resume) throw const TransferInterrupted('Could not reach the other device yet.');
      rethrow;
    } on HandshakeFailed {
      if (resume) throw const TransferInterrupted('Could not reach the other device yet.');
      rethrow;
    }
    final control = link.socket;
    _control = control;
    control.setOption(SocketOption.tcpNoDelay, true);
    final reader = ByteReader(control);
    Timer? ticker;
    Completer<Map<String, Object?>>? ended;

    try {
      control.add(encodeJsonFrame({
        't': 'offer',
        'v': Hl.protocolVersion,
        'sid': sessionId,
        'from': me.toJson(),
        'proof': proofFor(key, link.peerCertDer),
        'key': base64.encode(_sessionKey),
        'tick': true,
        if (resume) 'resume': true,
        'files': [
          for (final i in items) OfferFile(path: i.relativePath, size: i.size).toJson(),
        ],
      }));
      await control.flush();

      final reply = await readJsonFrame(reader);
      switch (reply['t']) {
        case 'accept':
          break;
        case 'decline':
          throw const OfferDeclined();
        default:
          throw TransferFailed(_why(reply, 'The receiver refused the transfer.'));
      }
      _accepted = true;
      final sizes = [for (final i in items) i.size];
      final have = reply['have'] == null ? null : HaveMap.parse(reply['have'], sizes);
      if (have != null) {
        _sent = have.bytes;
        onHave?.call(have.segments);
        onProgress?.call(_sent, total);
      }
      onAccepted?.call();

      // Whatever the receiver says next, apart from "still here", ends the
      // session: `done`, `cancel` or `error`. Watch for it while data flows.
      final end = ended = Completer<Map<String, Object?>>();
      var lastHeard = DateTime.now();
      void finish(Map<String, Object?> m) {
        if (end.isCompleted) return;
        _remoteEnd = m;
        end.complete(m);
        if (m['t'] != 'done') {
          for (final s in _sockets) {
            s.destroy();
          }
        }
      }

      unawaited(() async {
        try {
          while (true) {
            final m = await readJsonFrame(reader);
            lastHeard = DateTime.now();
            if (m['t'] != 'tick') return finish(m);
          }
        } catch (_) {
          finish(const {'t': 'closed'});
        }
      }());
      final ticks = reply['tick'] == true;
      if (ticks) {
        ticker = Timer.periodic(heartbeat, (_) {
          try {
            control.add(encodeJsonFrame({'t': 'tick'}));
          } catch (_) {}
          if (DateTime.now().difference(lastHeard) > lostAfter) finish(const {'t': 'lost'});
        });
      }

      final jobs = planJobs(sizes, chunkSize: chunkSize, have: have);
      final queue = ListQueue<Job>.of(jobs);
      final lanes = math.min(streams, jobs.length);
      if (lanes > 0) {
        await Future.wait(
          [for (var i = 0; i < lanes; i++) _lane(queue)],
          eagerError: true,
        );
      }

      // An older receiver does not say "still here": give it a minute.
      final last = ticks ? await end.future : await end.future.timeout(const Duration(seconds: 60));
      if (last['t'] != 'done') throw _remoteStop(last);
      clock.stop();
      return SendResult(bytes: _sent, elapsed: clock.elapsed);
    } on OfferDeclined {
      rethrow;
    } catch (e) {
      if (_cancelled) throw const TransferCancelled('Cancelled.');
      if (_remoteEnd == null && ended != null && !ended.isCompleted && _dropped(e)) {
        // A receiver that cancels closes the data lanes at once, while its
        // reason is still on its way through TLS: give it a moment.
        await ended.future.timeout(const Duration(milliseconds: 500), onTimeout: () => const {});
      }
      final remote = _remoteEnd;
      final kind = remote?['t'];
      if (kind == 'cancel' || kind == 'error') throw _remoteStop(remote!);
      if ((_accepted || resume) && _dropped(e)) {
        // Not a cancel: the receiver keeps what arrived for a resume.
        throw const TransferInterrupted('The connection dropped.');
      }
      try {
        control.add(encodeJsonFrame({'t': 'cancel', 'why': 'Sender error'}));
        await control.flush();
      } catch (_) {}
      if (e is TransferFailed || e is TransferCancelled) rethrow;
      throw TransferFailed('Send failed: $e');
    } finally {
      ticker?.cancel();
      for (final s in _sockets) {
        s.destroy();
      }
      control.destroy();
      await reader.cancel();
    }
  }

  /// True when [e] means the network went away, not that something broke.
  bool _dropped(Object e) {
    final kind = _remoteEnd?['t'];
    if (kind == 'closed' || kind == 'lost') return true;
    return e is SocketException || e is ConnectionClosed || e is TimeoutException || e is OSError;
  }

  Future<Socket> _connectLane() async {
    if (_cancelled) throw const TransferCancelled('Cancelled.');
    final s = await Socket.connect(host, port, timeout: const Duration(seconds: 8));
    s.done.ignore(); // write errors already surface through flush and reads
    if (_cancelled) {
      s.destroy();
      throw const TransferCancelled('Cancelled.');
    }
    return s;
  }

  /// One data connection: takes jobs until the queue is empty.
  ///
  /// Double-buffered: while one chunk is on the wire waiting for its ack, the
  /// next one is already being read from disk and sealed, so disk, cipher
  /// and network work overlap instead of taking turns.
  Future<void> _lane(ListQueue<Job> queue) async {
    final socket = await _connectLane();
    _sockets.add(socket);
    final reader = ByteReader(socket, highWater: 64 * 1024);
    final files = _FileReader(items);
    final (sealer, hello) = SealedLane.open(sessionId, _sessionKey);
    var buf = Uint8List(0);
    var spare = Uint8List(0);

    // Reads [job] into [into] (growing it if needed) and seals it. Returns
    // the buffer actually used, the frame header and the tag.
    Future<(Uint8List, Uint8List, Uint8List)> load(Job job, Uint8List into) async {
      final b = into.length < job.length ? Uint8List(job.length) : into;
      await files.read(job, b);
      final (header, tag) = await sealer.seal(job, b);
      return (b, header, tag);
    }

    Job? take() => queue.isEmpty ? null : queue.removeFirst();

    Future<(Uint8List, Uint8List, Uint8List)>? pending;
    try {
      socket.add(hello);
      var next = take();
      if (next != null) pending = load(next, buf);
      while (next != null) {
        if (_cancelled) throw const TransferCancelled('Cancelled.');
        final job = next;
        var (loaded, header, tag) = await pending!;
        buf = loaded;

        // Start on the following chunk before this one goes out.
        next = take();
        pending = next == null ? null : load(next, spare);

        for (var attempt = 1;; attempt++) {
          if (attempt > 1) {
            // Sealed again from the file, under a new nonce. The prefetch
            // reads through the same file handle, so let it finish first.
            await pending;
            (_, header, tag) = await load(job, buf);
          }
          final sentTag = debugCorruptOnce.remove(job.id) ? (Uint8List.fromList(tag)..[0] ^= 1) : tag;
          socket.add(header);
          socket.add(Uint8List.sublistView(buf, 0, job.length));
          socket.add(sentTag);
          await socket.flush();

          final h = await readFrameHeader(reader);
          if (h.type != FrameType.ack) throw const ProtocolException('expected ack');
          final (id, status) = await readAckBody(reader, h.length);
          if (id != job.id) throw const ProtocolException('ack for the wrong chunk');
          if (status == AckStatus.ok) break;
          if (attempt >= 3) {
            throw const TransferFailed('A chunk kept arriving corrupted. Check the network.');
          }
        }
        _sent += job.length;
        onProgress?.call(_sent, total);
        onChunk?.call(job.segments);

        // This buffer is free again; the prefetch used the other one.
        final t = spare;
        spare = buf;
        buf = t;
      }
    } finally {
      // A prefetch may still be running if we are bailing out early.
      if (pending != null) await pending.then((_) {}, onError: (Object _) {});
      await files.close();
      _sockets.remove(socket);
      socket.destroy();
      await reader.cancel();
    }
  }

  static String _why(Map<String, Object?> m, String fallback) {
    final w = m['why'];
    return w is String && w.isNotEmpty ? w : fallback;
  }

  static Exception _remoteStop(Map<String, Object?> m) => switch (m['t']) {
        'cancel' => TransferCancelled(_why(m, 'The receiver cancelled the transfer.')),
        'error' => TransferFailed(_why(m, 'The receiver reported an error.')),
        _ => const TransferInterrupted('The connection dropped.'),
      };
}

/// Reads job data from disk, keeping the last file open because consecutive
/// slices of a big file usually come one after another.
class _FileReader {
  _FileReader(this.items);

  final List<SendItem> items;
  int _openIndex = -1;
  RandomAccessFile? _raf;

  Future<void> read(Job job, Uint8List buf) async {
    var o = 0;
    for (final s in job.segments) {
      if (s.fileIndex != _openIndex) {
        await _raf?.close();
        _raf = await File(items[s.fileIndex].path).open();
        _openIndex = s.fileIndex;
      }
      final raf = _raf!;
      await raf.setPosition(s.offset);
      var got = 0;
      while (got < s.length) {
        final n = await raf.readInto(buf, o + got, o + s.length);
        if (n == 0) {
          throw TransferFailed('${items[s.fileIndex].relativePath} changed while sending.');
        }
        got += n;
      }
      o += s.length;
    }
  }

  Future<void> close() async {
    await _raf?.close();
    _raf = null;
    _openIndex = -1;
  }
}
