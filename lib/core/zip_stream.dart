import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// One file to put in a zip.
class ZipEntry {
  const ZipEntry({required this.name, required this.path, required this.size});

  /// The name inside the zip, with `/` between folders.
  final String name;

  /// Where to read it from.
  final String path;
  final int size;
}

/// Writes a zip as a stream, without compression and without reading any
/// file twice: each file's checksum goes in a descriptor after its data.
///
/// The total length is known before the first byte ([length]), so a server
/// can send a Content-Length and a browser can tell a cut-off download from
/// a finished one. Zip64 records are added only when a file or the archive
/// passes 4 GB, or there are more than 65,535 files.
class ZipStream {
  ZipStream(List<ZipEntry> entries, {DateTime? time})
      : entries = List.unmodifiable(entries),
        _names = [for (final e in entries) utf8.encode(_clean(e.name))],
        _dos = _dosTime(time ?? DateTime.now()) {
    var offset = 0;
    for (var i = 0; i < this.entries.length; i++) {
      _offsets.add(offset);
      offset += _localHeaderLength(i) + this.entries[i].size + _descriptorLength(i);
    }
    _centralStart = offset;
    var central = 0;
    for (var i = 0; i < this.entries.length; i++) {
      central += _centralLength(i);
    }
    _centralSize = central;
    length = _centralStart + _centralSize + _endLength;
  }

  final List<ZipEntry> entries;
  final List<Uint8List> _names;
  final (int, int) _dos;
  final _offsets = <int>[];
  late final int _centralStart;
  late final int _centralSize;

  /// Bytes in the whole zip.
  late final int length;

  static const _max32 = 0xFFFFFFFF;
  static const _max16 = 0xFFFF;

  bool get _zip64 =>
      entries.length >= _max16 ||
      _centralStart >= _max32 ||
      _centralSize >= _max32 ||
      Iterable<int>.generate(entries.length).any(_bigAt);

  int _localHeaderLength(int i) => 30 + _names[i].length;

  int _descriptorLength(int i) => entries[i].size >= _max32 ? 24 : 16;

  int _centralLength(int i) => 46 + _names[i].length + (_bigAt(i) ? 28 : 0);

  // Offsets are known while measuring, so this works before _offsets is full.
  bool _bigAt(int i) => entries[i].size >= _max32 || _offsets[i] >= _max32;

  int get _endLength => 22 + (_zip64 ? 56 + 20 : 0);

  /// The zip, in pieces. [onData] is told how many bytes of file data have
  /// gone out so far, after each piece of a file, and [onFileDone] when a
  /// file is complete. Cancel the subscription to stop reading files.
  Stream<List<int>> bytes({void Function(int sent)? onData, void Function(int index)? onFileDone}) async* {
    final crcs = <int>[];
    var sent = 0;
    for (var i = 0; i < entries.length; i++) {
      final e = entries[i];
      yield _localHeader(i);
      final crc = Crc32();
      var read = 0;
      await for (final chunk in File(e.path).openRead(0, e.size)) {
        crc.add(chunk);
        read += chunk.length;
        sent += chunk.length;
        yield chunk;
        onData?.call(sent);
      }
      if (read != e.size) {
        throw FileSystemException('The file changed while it was being sent', e.path);
      }
      crcs.add(crc.value);
      yield _descriptor(i, crc.value);
      onFileDone?.call(i);
    }
    final central = BytesBuilder(copy: false);
    for (var i = 0; i < entries.length; i++) {
      central.add(_central(i, crcs[i]));
    }
    yield central.takeBytes();
    yield _end();
  }

  Uint8List _localHeader(int i) {
    final name = _names[i];
    final b = _Writer(30 + name.length)
      ..u32(0x04034b50)
      ..u16(entries[i].size >= _max32 ? 45 : 20)
      ..u16(0x0808) // sizes in a descriptor; names in UTF-8
      ..u16(0) // stored
      ..u16(_dos.$1)
      ..u16(_dos.$2)
      ..u32(0)
      ..u32(0)
      ..u32(0)
      ..u16(name.length)
      ..u16(0)
      ..bytes(name);
    return b.done();
  }

  Uint8List _descriptor(int i, int crc) {
    final size = entries[i].size;
    final b = _Writer(_descriptorLength(i))
      ..u32(0x08074b50)
      ..u32(crc);
    if (size >= _max32) {
      b
        ..u64(size)
        ..u64(size);
    } else {
      b
        ..u32(size)
        ..u32(size);
    }
    return b.done();
  }

  Uint8List _central(int i, int crc) {
    final name = _names[i];
    final big = _bigAt(i);
    final size = entries[i].size;
    final b = _Writer(_centralLength(i))
      ..u32(0x02014b50)
      ..u16(45)
      ..u16(big ? 45 : 20)
      ..u16(0x0808)
      ..u16(0)
      ..u16(_dos.$1)
      ..u16(_dos.$2)
      ..u32(crc)
      ..u32(big ? _max32 : size)
      ..u32(big ? _max32 : size)
      ..u16(name.length)
      ..u16(big ? 28 : 0)
      ..u16(0) // comment
      ..u16(0) // disk
      ..u16(0) // internal attributes
      ..u32(0) // external attributes
      ..u32(big ? _max32 : _offsets[i])
      ..bytes(name);
    if (big) {
      b
        ..u16(0x0001)
        ..u16(24)
        ..u64(size)
        ..u64(size)
        ..u64(_offsets[i]);
    }
    return b.done();
  }

  Uint8List _end() {
    final count = entries.length;
    final b = _Writer(_endLength);
    if (_zip64) {
      final end64 = _centralStart + _centralSize;
      b
        ..u32(0x06064b50)
        ..u64(44)
        ..u16(45)
        ..u16(45)
        ..u32(0)
        ..u32(0)
        ..u64(count)
        ..u64(count)
        ..u64(_centralSize)
        ..u64(_centralStart)
        ..u32(0x07064b50)
        ..u32(0)
        ..u64(end64)
        ..u32(1);
    }
    b
      ..u32(0x06054b50)
      ..u16(0)
      ..u16(0)
      ..u16(count >= _max16 ? _max16 : count)
      ..u16(count >= _max16 ? _max16 : count)
      ..u32(_centralSize >= _max32 ? _max32 : _centralSize)
      ..u32(_centralStart >= _max32 ? _max32 : _centralStart)
      ..u16(0);
    return b.done();
  }

  /// No leading slash, no `..`, no backslashes.
  static String _clean(String name) {
    final parts = name
        .replaceAll('\\', '/')
        .split('/')
        .where((s) => s.isNotEmpty && s != '.' && s != '..')
        .toList();
    return parts.isEmpty ? 'file' : parts.join('/');
  }

  static (int, int) _dosTime(DateTime t) {
    final y = t.year < 1980 ? 1980 : (t.year > 2107 ? 2107 : t.year);
    final time = (t.hour << 11) | (t.minute << 5) | (t.second ~/ 2);
    final date = ((y - 1980) << 9) | (t.month << 5) | t.day;
    return (time, date);
  }
}

class _Writer {
  _Writer(int length) : _data = ByteData(length);

  final ByteData _data;
  int _at = 0;

  void u16(int v) {
    _data.setUint16(_at, v, Endian.little);
    _at += 2;
  }

  void u32(int v) {
    _data.setUint32(_at, v, Endian.little);
    _at += 4;
  }

  void u64(int v) {
    u32(v & 0xFFFFFFFF);
    u32(v >> 32);
  }

  void bytes(List<int> b) {
    final out = _data.buffer.asUint8List();
    out.setRange(_at, _at + b.length, b);
    _at += b.length;
  }

  Uint8List done() {
    assert(_at == _data.lengthInBytes, 'wrote $_at of ${_data.lengthInBytes} bytes');
    return _data.buffer.asUint8List();
  }
}

/// CRC-32 (the zip and PNG checksum), fed in pieces.
class Crc32 {
  int _crc = 0xFFFFFFFF;

  static final Uint32List _table = () {
    final t = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
      }
      t[n] = c;
    }
    return t;
  }();

  void add(List<int> data) {
    var c = _crc;
    final t = _table;
    for (var i = 0; i < data.length; i++) {
      c = t[(c ^ data[i]) & 0xFF] ^ (c >> 8);
    }
    _crc = c;
  }

  int get value => _crc ^ 0xFFFFFFFF;
}
