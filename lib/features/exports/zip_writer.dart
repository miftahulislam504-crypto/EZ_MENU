import 'dart:convert';
import 'dart:typed_data';

/// A zip file with every entry stored as it is (no compression). That is all an .xlsx needs, and it
/// needs no package. Names are written as UTF-8. Files up to 4 GB and 65,535 entries, which is far more
/// than a spreadsheet export will ever hold.

final List<int> _crcTable = _makeCrcTable();

List<int> _makeCrcTable() {
  final table = List<int>.filled(256, 0);
  for (var n = 0; n < 256; n++) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1);
    }
    table[n] = c;
  }
  return table;
}

/// The CRC-32 checksum a zip entry carries.
int crc32(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final byte in data) {
    c = _crcTable[(c ^ byte) & 0xFF] ^ (c >> 8);
  }
  return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// The date and time as the two 16 bit numbers zip uses. Years before 1980 are written as 1980.
({int date, int time}) dosDateTime(DateTime moment) {
  final t = moment.toUtc();
  final year = t.year < 1980 ? 1980 : t.year;
  return (
    date: ((year - 1980) << 9) | (t.month << 5) | t.day,
    time: (t.hour << 11) | (t.minute << 5) | (t.second ~/ 2),
  );
}

void _u16(BytesBuilder out, int value) {
  out.addByte(value & 0xFF);
  out.addByte((value >> 8) & 0xFF);
}

void _u32(BytesBuilder out, int value) {
  out.addByte(value & 0xFF);
  out.addByte((value >> 8) & 0xFF);
  out.addByte((value >> 16) & 0xFF);
  out.addByte((value >> 24) & 0xFF);
}

/// Builds the zip. [files] keeps its order. [modified] is the time stamped on every entry, fixed by default so the
/// same input always gives the same bytes.
Uint8List buildStoredZip(Map<String, List<int>> files, {DateTime? modified}) {
  if (files.length > 0xFFFF) throw ArgumentError('A zip file holds at most 65,535 entries.');
  final stamp = dosDateTime(modified ?? DateTime.utc(2026, 1, 1));
  final out = BytesBuilder(copy: false);
  final central = BytesBuilder(copy: false);
  var count = 0;

  files.forEach((name, data) {
    final nameBytes = utf8.encode(name);
    final crc = crc32(data);
    final offset = out.length;

    // Local file header
    _u32(out, 0x04034B50);
    _u16(out, 20);
    _u16(out, 0x0800);
    _u16(out, 0);
    _u16(out, stamp.time);
    _u16(out, stamp.date);
    _u32(out, crc);
    _u32(out, data.length);
    _u32(out, data.length);
    _u16(out, nameBytes.length);
    _u16(out, 0);
    out.add(nameBytes);
    out.add(data);

    // Central directory entry
    _u32(central, 0x02014B50);
    _u16(central, 20);
    _u16(central, 20);
    _u16(central, 0x0800);
    _u16(central, 0);
    _u16(central, stamp.time);
    _u16(central, stamp.date);
    _u32(central, crc);
    _u32(central, data.length);
    _u32(central, data.length);
    _u16(central, nameBytes.length);
    _u16(central, 0);
    _u16(central, 0);
    _u16(central, 0);
    _u16(central, 0);
    _u32(central, 0);
    _u32(central, offset);
    central.add(nameBytes);
    count++;
  });

  final centralOffset = out.length;
  final centralBytes = central.takeBytes();
  out.add(centralBytes);

  // End of central directory
  _u32(out, 0x06054B50);
  _u16(out, 0);
  _u16(out, 0);
  _u16(out, count);
  _u16(out, count);
  _u32(out, centralBytes.length);
  _u32(out, centralOffset);
  _u16(out, 0);
  return out.takeBytes();
}
