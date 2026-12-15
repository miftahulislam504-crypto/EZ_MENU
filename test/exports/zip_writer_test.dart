import 'dart:convert';
import 'dart:typed_data';

import 'package:ez_menu/features/exports/zip_writer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'zip_reader.dart';

void main() {
  group('crc32', () {
    test('matches the published check value', () {
      expect(crc32(utf8.encode('123456789')), 0xCBF43926);
    });

    test('is zero for no data', () {
      expect(crc32(const <int>[]), 0);
    });

    test('changes when a byte changes', () {
      expect(crc32(utf8.encode('abc')), isNot(crc32(utf8.encode('abd'))));
    });
  });

  group('dosDateTime', () {
    test('packs a date and a time', () {
      final stamp = dosDateTime(DateTime.utc(2026, 3, 9, 14, 30, 10));
      expect(stamp.date, ((2026 - 1980) << 9) | (3 << 5) | 9);
      expect(stamp.time, (14 << 11) | (30 << 5) | 5);
    });

    test('never goes before 1980', () {
      expect(dosDateTime(DateTime.utc(1970, 1, 1)).date >> 9, 0);
    });
  });

  group('buildStoredZip', () {
    test('writes every file and reads back the same bytes', () {
      final zip = buildStoredZip({
        'a.txt': utf8.encode('hello'),
        'dir/b.xml': utf8.encode('<x>ক্যাফে</x>'),
        'empty.bin': const <int>[],
      });
      final files = readZip(zip);
      expect(files.keys.toList(), ['a.txt', 'dir/b.xml', 'empty.bin']);
      expect(utf8.decode(files['a.txt']!), 'hello');
      expect(utf8.decode(files['dir/b.xml']!), '<x>ক্যাফে</x>');
      expect(files['empty.bin'], isEmpty);
    });

    test('gives the same bytes for the same input', () {
      final a = buildStoredZip({'a.txt': utf8.encode('hello')});
      final b = buildStoredZip({'a.txt': utf8.encode('hello')});
      expect(a, b);
    });

    test('starts with the local header signature', () {
      final zip = buildStoredZip({'a.txt': utf8.encode('hello')});
      expect(zip.sublist(0, 4), [0x50, 0x4B, 0x03, 0x04]);
    });

    test('marks names as UTF-8', () {
      final zip = buildStoredZip({'a.txt': utf8.encode('x')});
      final flags = ByteData.sublistView(zip).getUint16(6, Endian.little);
      expect(flags & 0x0800, 0x0800);
    });
  });
}
