import 'dart:convert';
import 'dart:typed_data';

import 'package:ez_menu/features/exports/zip_writer.dart';
import 'package:flutter_test/flutter_test.dart';

/// Reads a zip back through its central directory, the way an unzip program does.
Map<String, Uint8List> readZip(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  // The end record is the last 22 bytes when there is no comment.
  final end = bytes.length - 22;
  expect(data.getUint32(end, Endian.little), 0x06054B50);
  final count = data.getUint16(end + 10, Endian.little);
  final centralSize = data.getUint32(end + 12, Endian.little);
  final centralOffset = data.getUint32(end + 16, Endian.little);
  expect(centralOffset + centralSize, end);
  final files = <String, Uint8List>{};
  var p = centralOffset;
  for (var i = 0; i < count; i++) {
    expect(data.getUint32(p, Endian.little), 0x02014B50);
    final crc = data.getUint32(p + 16, Endian.little);
    final size = data.getUint32(p + 24, Endian.little);
    final nameLength = data.getUint16(p + 28, Endian.little);
    final extraLength = data.getUint16(p + 30, Endian.little);
    final commentLength = data.getUint16(p + 32, Endian.little);
    final local = data.getUint32(p + 42, Endian.little);
    final name = utf8.decode(bytes.sublist(p + 46, p + 46 + nameLength));
    // Local header: 30 bytes, then the name, then the data.
    expect(data.getUint32(local, Endian.little), 0x04034B50);
    final localNameLength = data.getUint16(local + 26, Endian.little);
    final localExtraLength = data.getUint16(local + 28, Endian.little);
    final start = local + 30 + localNameLength + localExtraLength;
    final content = Uint8List.fromList(bytes.sublist(start, start + size));
    expect(crc32(content), crc, reason: 'checksum of $name');
    files[name] = content;
    p += 46 + nameLength + extraLength + commentLength;
  }
  return files;
}
