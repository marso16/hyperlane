import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hyperlane/core/zip_stream.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('hl-zip-'));
  tearDown(() => dir.deleteSync(recursive: true));

  ZipEntry file(String name, List<int> data) {
    final f = File(p.join(dir.path, name.replaceAll('/', '_')))..writeAsBytesSync(data);
    return ZipEntry(name: name, path: f.path, size: data.length);
  }

  test('CRC-32 matches the standard check value', () {
    final c = Crc32()..add(ascii.encode('12345'))..add(ascii.encode('6789'));
    expect(c.value, 0xCBF43926);
  });

  test('the zip is exactly as long as promised and lists every file', () async {
    final entries = [
      file('notes.txt', utf8.encode('hello')),
      file('photos/beach.jpg', List.generate(70000, (i) => i % 251)),
      file('empty', const []),
      file('../../evil.txt', utf8.encode('x')),
    ];
    final zip = ZipStream(entries, time: DateTime(2026, 12, 21, 10, 30));
    final sent = <int>[];
    final done = <int>[];
    final out = BytesBuilder();
    await for (final b in zip.bytes(onData: sent.add, onFileDone: done.add)) {
      out.add(b);
    }
    final bytes = out.takeBytes();
    expect(bytes.length, zip.length);
    expect(done, [0, 1, 2, 3]);
    expect(sent.last, 5 + 70000 + 1);

    // End of central directory: four files, central directory where it says.
    final end = ByteData.sublistView(bytes, bytes.length - 22);
    expect(end.getUint32(0, Endian.little), 0x06054b50);
    expect(end.getUint16(10, Endian.little), 4);
    final cdSize = end.getUint32(12, Endian.little);
    final cdStart = end.getUint32(16, Endian.little);
    expect(cdStart + cdSize, bytes.length - 22);

    // Walk the central directory and check each name and checksum.
    final names = <String>[];
    var at = cdStart;
    final view = ByteData.sublistView(bytes);
    while (at < cdStart + cdSize) {
      expect(view.getUint32(at, Endian.little), 0x02014b50);
      final crc = view.getUint32(at + 16, Endian.little);
      final size = view.getUint32(at + 24, Endian.little);
      final nameLen = view.getUint16(at + 28, Endian.little);
      final extra = view.getUint16(at + 30, Endian.little);
      final local = view.getUint32(at + 42, Endian.little);
      final name = utf8.decode(bytes.sublist(at + 46, at + 46 + nameLen));
      names.add(name);
      final dataStart = local + 30 + nameLen;
      final data = bytes.sublist(dataStart, dataStart + size);
      expect((Crc32()..add(data)).value, crc, reason: name);
      at += 46 + nameLen + extra;
    }
    expect(names, ['notes.txt', 'photos/beach.jpg', 'empty', 'evil.txt']);
  });
}
