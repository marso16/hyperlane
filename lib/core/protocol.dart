import 'dart:convert';
import 'dart:typed_data';

import 'byte_reader.dart';

/// Hyperlane wire protocol, version 2.
///
/// Every TCP connection carries frames: `[type u8][length u32 BE][payload]`.
///
/// * A **control** connection runs over TLS 1.3 (see `secure_link.dart`) and
///   starts with an `offer` JSON frame from the sender, signed for this
///   receiver and carrying a fresh session key. The receiver answers
///   `accept` or `decline`, and later `done`. `ping`, `forget` and `pair`
///   connections are TLS too.
/// * A **data** connection is plain TCP, opened by a [FrameType.lane] hello
///   that proves the session key, then carries sealed chunk frames (sender
///   to receiver) and ack frames (back).
///
/// Chunk payload: `[jobId u32][segCount u16][counter u64]`, then `segCount`
/// segments of `[fileIndex u32][offset u64][length u32]`, then the bytes of
/// all segments in order, encrypted with ChaCha20-Poly1305, then the 16-byte
/// tag. One chunk can hold a slice of a big file or a bundle of many small
/// files.
///
/// Version 1 (Hyperlane 1.0) was the same without TLS, with a `data` JSON
/// greeting and an xxh64 checksum where the counter is. A 1.1 receiver
/// still recognises its first byte, to tell 1.0 devices to update.
abstract final class Hl {
  static const protocolVersion = 2;
  static const transferPort = 53318;

  /// UDP port and multicast group for finding devices on the LAN.
  static const discoveryPort = 53319;
  static const discoveryGroup = '239.255.83.17';

  static const chunkSize = 8 * 1024 * 1024;
  static const smallFile = 1024 * 1024;
  static const defaultStreams = 4;

  static const maxJsonFrame = 4 * 1024 * 1024;
  static const maxChunkData = 64 * 1024 * 1024;
  static const maxSegments = 4096;
  static const maxFiles = 200000;
}

abstract final class FrameType {
  static const json = 1;
  static const chunk = 2;
  static const ack = 3;

  /// Opens a sealed data lane (see `SealedLane`).
  static const lane = 4;
}

abstract final class AckStatus {
  static const ok = 0;
  static const badChecksum = 1;
}

class ProtocolException implements Exception {
  const ProtocolException(this.message);
  final String message;
  @override
  String toString() => 'ProtocolException: $message';
}

/// A byte range of one file inside a chunk.
class Segment {
  const Segment(this.fileIndex, this.offset, this.length);
  final int fileIndex;
  final int offset;
  final int length;

  @override
  bool operator ==(Object other) =>
      other is Segment &&
      other.fileIndex == fileIndex &&
      other.offset == offset &&
      other.length == length;

  @override
  int get hashCode => Object.hash(fileIndex, offset, length);

  @override
  String toString() => 'Segment(#$fileIndex @$offset +$length)';
}

/// One unit of work: a chunk sent over a data connection and acknowledged.
class Job {
  Job(this.id, this.segments)
      : length = segments.fold(0, (sum, s) => sum + s.length);
  final int id;
  final List<Segment> segments;
  final int length;
}

/// A file as described in an offer.
class OfferFile {
  const OfferFile({required this.path, required this.size});

  /// Relative path using `/` separators, e.g. `photos/2026/beach.jpg`.
  final String path;
  final int size;

  Map<String, Object> toJson() => {'path': path, 'size': size};

  static OfferFile fromJson(Object? json) {
    if (json is! Map) throw const ProtocolException('bad file entry');
    final path = json['path'];
    final size = json['size'];
    if (path is! String || path.isEmpty || path.length > 4096) {
      throw const ProtocolException('bad file path');
    }
    if (size is! int || size < 0 || size > (1 << 53)) {
      throw const ProtocolException('bad file size');
    }
    return OfferFile(path: path, size: size);
  }
}

/// Who is on the other end.
class PeerInfo {
  const PeerInfo({required this.id, required this.name, required this.os});
  final String id;
  final String name;
  final String os;

  Map<String, Object> toJson() => {'id': id, 'name': name, 'os': os};

  static PeerInfo fromJson(Object? json) {
    if (json is! Map) return const PeerInfo(id: '', name: 'Unknown', os: 'DEV');
    String str(String k, String fallback, int max) {
      final v = json[k];
      if (v is! String || v.isEmpty) return fallback;
      return v.length > max ? v.substring(0, max) : v;
    }

    return PeerInfo(
      id: str('id', '', 64),
      name: str('name', 'Unknown', 64),
      os: str('os', 'DEV', 3),
    );
  }
}

// ---------------------------------------------------------------- encoding

Uint8List encodeJsonFrame(Map<String, Object?> message) {
  final body = utf8.encode(jsonEncode(message));
  final out = Uint8List(5 + body.length);
  final bd = ByteData.sublistView(out);
  bd.setUint8(0, FrameType.json);
  bd.setUint32(1, body.length);
  out.setRange(5, out.length, body);
  return out;
}

/// Frame header plus chunk header; the data (and [extra] bytes after it,
/// such as a tag) follow separately.
Uint8List encodeChunkHeader(Job job, int hash, {int extra = 0}) {
  final headerLen = 14 + 16 * job.segments.length;
  final out = Uint8List(5 + headerLen);
  final bd = ByteData.sublistView(out);
  bd.setUint8(0, FrameType.chunk);
  bd.setUint32(1, headerLen + job.length + extra);
  bd.setUint32(5, job.id);
  bd.setUint16(9, job.segments.length);
  bd.setUint64(11, hash);
  var o = 19;
  for (final s in job.segments) {
    bd.setUint32(o, s.fileIndex);
    bd.setUint64(o + 4, s.offset);
    bd.setUint32(o + 12, s.length);
    o += 16;
  }
  return out;
}

Uint8List encodeAck(int jobId, int status) {
  final out = Uint8List(10);
  ByteData.sublistView(out)
    ..setUint8(0, FrameType.ack)
    ..setUint32(1, 5)
    ..setUint32(5, jobId)
    ..setUint8(9, status);
  return out;
}

// ---------------------------------------------------------------- decoding

class FrameHeader {
  const FrameHeader(this.type, this.length);
  final int type;
  final int length;
}

Future<FrameHeader> readFrameHeader(ByteReader r) async {
  final b = await r.read(5);
  final bd = ByteData.sublistView(b);
  return FrameHeader(bd.getUint8(0), bd.getUint32(1));
}

/// Reads one JSON frame and returns its map. Throws on any other frame type.
Future<Map<String, Object?>> readJsonFrame(ByteReader r) async {
  final h = await readFrameHeader(r);
  if (h.type != FrameType.json) {
    throw ProtocolException('expected a message, got frame type ${h.type}');
  }
  return readJsonBody(r, h.length);
}

Future<Map<String, Object?>> readJsonBody(ByteReader r, int length) async {
  if (length > Hl.maxJsonFrame) throw const ProtocolException('message too large');
  final body = await r.read(length);
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(body));
  } on FormatException {
    throw const ProtocolException('malformed message');
  }
  if (decoded is! Map<String, Object?>) {
    throw const ProtocolException('message is not an object');
  }
  return decoded;
}

class ChunkHeader {
  const ChunkHeader(this.jobId, this.hash, this.segments, this.dataLength);
  final int jobId;
  final int hash;
  final List<Segment> segments;
  final int dataLength;
}

/// Reads the chunk header that follows a chunk frame header of [frameLength].
/// Validates every segment against [fileSizes]. [extra] bytes (a tag) follow
/// the data.
Future<ChunkHeader> readChunkHeader(
  ByteReader r,
  int frameLength,
  List<int> fileSizes, {
  int extra = 0,
}) async {
  if (frameLength < 14) throw const ProtocolException('chunk too short');
  final fixed = ByteData.sublistView(await r.read(14));
  final jobId = fixed.getUint32(0);
  final count = fixed.getUint16(4);
  final hash = fixed.getUint64(6);
  if (count == 0 || count > Hl.maxSegments) {
    throw const ProtocolException('bad segment count');
  }
  final headerLen = 14 + 16 * count;
  if (frameLength < headerLen + extra) throw const ProtocolException('chunk too short');
  final dataLength = frameLength - headerLen - extra;
  if (dataLength > Hl.maxChunkData) throw const ProtocolException('chunk too large');

  final sb = ByteData.sublistView(await r.read(16 * count));
  final segments = <Segment>[];
  var sum = 0;
  for (var i = 0; i < count; i++) {
    final s = Segment(
      sb.getUint32(i * 16),
      sb.getUint64(i * 16 + 4),
      sb.getUint32(i * 16 + 12),
    );
    if (s.fileIndex >= fileSizes.length ||
        s.offset < 0 ||
        s.offset + s.length > fileSizes[s.fileIndex]) {
      throw ProtocolException('segment out of range: $s');
    }
    sum += s.length;
    segments.add(s);
  }
  if (sum != dataLength) throw const ProtocolException('segment lengths mismatch');
  return ChunkHeader(jobId, hash, segments, dataLength);
}

/// Reads the body of an ack frame (after its header).
Future<(int jobId, int status)> readAckBody(ByteReader r, int length) async {
  if (length != 5) throw const ProtocolException('bad ack');
  final bd = ByteData.sublistView(await r.read(5));
  return (bd.getUint32(0), bd.getUint8(4));
}
