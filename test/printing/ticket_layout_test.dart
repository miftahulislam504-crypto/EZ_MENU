import 'dart:typed_data';

import 'package:ez_menu/features/printing/escpos_builder.dart';
import 'package:ez_menu/features/printing/printing_models.dart';
import 'package:ez_menu/features/printing/raster.dart';
import 'package:ez_menu/features/printing/ticket_bytes.dart';
import 'package:ez_menu/features/printing/ticket_layout.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime printed = DateTime(2026, 12, 10, 14, 30);

Map<String, dynamic> payload() => {
      'event': 'accepted',
      'station_name': 'Grill',
      'order_type': 'dine_in',
      'table_name': 'T4',
      'order_no': '1001',
      'customer': 'Rahim',
      'note': 'No onions anywhere',
      'placed_at': DateTime(2026, 12, 10, 14, 25).toUtc().toIso8601String(),
      'items': [
        {
          'name_en': 'Beef burger',
          'name_bn': 'বিফ বার্গার',
          'quantity': 2,
          'options': [
            {'name_en': 'Extra cheese', 'name_bn': 'আরও চিজ'},
          ],
          'note': 'Well done',
        },
        {'name_en': 'Grilled chicken with a very long name that must wrap onto more lines', 'quantity': 1},
        {'name_en': 'Fries', 'quantity': 3, 'is_addition': true},
      ],
    };

Printer printer({int paper = 80, int copies = 1, bool cut = true, bool drawer = false}) => Printer(
      id: 'p1',
      branchId: 'b1',
      name: 'Kitchen',
      kind: 'kitchen',
      connection: 'network',
      host: '192.168.1.50',
      paperWidthMm: paper,
      copies: copies,
      cutPaper: cut,
      openDrawer: drawer,
    );

int count(List<int> bytes, List<int> pattern) {
  var n = 0;
  for (var i = 0; i + pattern.length <= bytes.length; i++) {
    var same = true;
    for (var k = 0; k < pattern.length; k++) {
      if (bytes[i + k] != pattern[k]) {
        same = false;
        break;
      }
    }
    if (same) n++;
  }
  return n;
}

void main() {
  group('kitchen ticket lines', () {
    test('heading, station, table and order number', () {
      final lines = kitchenTicketLines(payload(), bangla: false, printedAt: printed);
      final texts = lines.map((l) => l.text).toList();
      expect(texts.first, 'New order');
      expect(texts, contains('Grill'));
      expect(texts, contains('Table T4'));
      expect(texts, contains('Order 1001'));
      expect(texts, contains('Customer: Rahim'));
      expect(texts, contains('Order note: No onions anywhere'));
      expect(lines.where((l) => l.large).length, 3);
    });

    test('dishes carry quantity, options and note and no price', () {
      final lines = kitchenTicketLines(payload(), bangla: false, printedAt: printed);
      final items = lines.where((l) => l.kind == TicketLineKind.item).toList();
      expect(items.length, 3);
      expect(items[0].quantity, '2 x');
      expect(items[0].text, 'Beef burger');
      expect(items[0].details, ['Extra cheese', 'Note: Well done']);
      expect(items[2].text, 'Fries (added)');
      expect(items.every((l) => l.right.isEmpty), isTrue);
    });

    test('Bangla names pass through in picture mode, English first', () {
      final lines = kitchenTicketLines(payload(), bangla: true, printedAt: printed);
      final first = lines.firstWhere((l) => l.kind == TicketLineKind.item);
      expect(first.text, 'Beef burger / বিফ বার্গার');
      expect(first.details.first, 'Extra cheese / আরও চিজ');
    });

    test('a takeaway order shows its type, an empty order says so', () {
      final lines = kitchenTicketLines({'order_type': 'takeaway', 'items': <dynamic>[]}, printedAt: printed);
      final texts = lines.map((l) => l.text).toList();
      expect(texts, contains('Takeaway'));
      expect(texts, contains('No dishes on this ticket.'));
    });

    test('priority orders are marked', () {
      final lines = kitchenTicketLines({...payload(), 'priority': true}, printedAt: printed);
      expect(lines.any((l) => l.text == 'Priority order'), isTrue);
    });

    test('the footer shows the print time', () {
      final lines = kitchenTicketLines(payload(), printedAt: printed);
      expect(lines.any((l) => l.text.contains('Printed ${ticketClock(printed)}')), isTrue);
      expect(ticketClock(printed), '2:30 pm');
    });
  });

  group('flattenForText', () {
    for (final chars in [32, 48]) {
      test('every line fits $chars characters', () {
        final lines = kitchenTicketLines(payload(), bangla: true, printedAt: printed);
        final flat = flattenForText(lines, chars);
        for (final line in flat) {
          final limit = line.large ? chars ~/ 2 : chars;
          expect(line.text.length, lessThanOrEqualTo(chars));
          if (line.large) expect(line.text.length, lessThanOrEqualTo(limit));
        }
      });
    }

    test('Bangla letters print as question marks and the English name stays', () {
      final lines = kitchenTicketLines(payload(), bangla: true, printedAt: printed);
      final flat = flattenForText(lines, 48);
      expect(flat.any((l) => l.text.startsWith('2 x Beef burger / ??')), isTrue);
      expect(hasUnprintableText(lines), isTrue);
      expect(hasUnprintableText(kitchenTicketLines(payload(), bangla: false, printedAt: printed)), isFalse);
    });

    test('a long dish name wraps with a hanging indent', () {
      final flat = flattenForText(kitchenTicketLines(payload(), bangla: false, printedAt: printed), 32);
      final at = flat.indexWhere((l) => l.text.startsWith('1 x Grilled chicken'));
      expect(at, greaterThan(-1));
      expect(flat[at + 1].text.startsWith('    '), isTrue);
    });

    test('details are listed under the dish with a dash', () {
      final flat = flattenForText(kitchenTicketLines(payload(), bangla: false, printedAt: printed), 48);
      expect(flat.any((l) => l.text == '  - Extra cheese'), isTrue);
      expect(flat.any((l) => l.text == '  - Note: Well done'), isTrue);
    });

    test('dividers fill the line and rows are padded to the full width', () {
      final flat = flattenForText(
        const [TicketLine.divider(), TicketLine.row('Total', '450.00')],
        32,
      );
      expect(flat[0].text, '-' * 32);
      expect(flat[1].text.length, 32);
      expect(flat[1].text.startsWith('Total'), isTrue);
      expect(flat[1].text.endsWith('450.00'), isTrue);
    });

    test('gap lines become blank lines', () {
      final flat = flattenForText(const [TicketLine.gap(2)], 32);
      expect(flat.length, 2);
      expect(flat.every((l) => l.text.isEmpty), isTrue);
    });
  });

  group('test page', () {
    test('states the paper width and the characters per line', () {
      final lines = testPageLines({'paper_width_mm': 58, 'printer_name': 'Bar', 'render_mode': 'image'}, chars: 32, printedAt: printed);
      expect(lines.any((l) => l.text == 'Paper: 58 mm, 32 characters per line'), isTrue);
      expect(lines.any((l) => l.text.contains('Bangla check')), isTrue);
      expect(lines.any((l) => l.text == 'Bar'), isTrue);
    });

    test('in text mode it says Bangla needs picture mode', () {
      final lines = testPageLines({'paper_width_mm': 80, 'render_mode': 'text'}, chars: 48, bangla: false, printedAt: printed);
      expect(lines.any((l) => l.text.contains('Bangla letters need picture mode')), isTrue);
      expect(lines.any((l) => l.text == 'Paper: 80 mm, 48 characters per line'), isTrue);
    });

    test('jobTicketLines picks by kind and has nothing for a receipt', () {
      expect(jobTicketLines('kitchen_ticket', payload(), paperWidthMm: 80, bangla: false, printedAt: printed), isNotEmpty);
      expect(jobTicketLines('test', {'paper_width_mm': 80}, paperWidthMm: 80, bangla: false, printedAt: printed), isNotEmpty);
      expect(jobTicketLines('receipt', {'order_id': 'x'}, paperWidthMm: 80, bangla: false), isEmpty);
    });
  });

  group('wrapWords and padColumns', () {
    test('wraps at spaces', () {
      expect(wrapWords('one two three', 7), ['one two', 'three']);
      expect(wrapWords('', 10), ['']);
    });

    test('cuts a word longer than the line', () {
      expect(wrapWords('abcdefghij', 4), ['abcd', 'efgh', 'ij']);
    });

    test('hanging indent on the later lines', () {
      expect(wrapWords('aa bb cc dd', 5, hanging: 2), ['aa bb', '  cc', '  dd']);
    });

    test('new lines are kept', () {
      expect(wrapWords('a\nb', 10), ['a', 'b']);
    });

    test('padColumns pads or gives up', () {
      expect(padColumns('ab', 'cd', 6), 'ab  cd');
      expect(padColumns('abc', 'def', 6), isNull);
      expect(padColumns('abc', 'de', 6), 'abc de');
    });

    test('ticketName and ticketClock', () {
      expect(ticketName('Tea', null, bangla: true), 'Tea');
      expect(ticketName('Tea', 'চা', bangla: false), 'Tea');
      expect(ticketName(null, 'চা', bangla: false), 'চা');
      expect(ticketName('Tea', 'Tea', bangla: true), 'Tea');
      expect(ticketClock(DateTime(2026, 1, 1, 9, 5)), '9:05 am');
    });
  });

  group('job bytes', () {
    final lines = kitchenTicketLines(payload(), bangla: false, printedAt: printed);

    test('a text job starts with initialise and ends with a cut', () {
      final bytes = buildTextJobBytes(lines, printer()).toList();
      expect(bytes.sublist(0, 5), [0x1B, 0x40, 0x1B, 0x74, 0x00]);
      expect(bytes.sublist(bytes.length - 6), [0x1B, 0x64, 3, 0x1D, 0x56, 0x01]);
      expect(count(bytes, 'Order 1001'.codeUnits), 1);
    });

    test('copies repeat the ticket and the cut', () {
      final bytes = buildTextJobBytes(lines, printer(copies: 3)).toList();
      expect(count(bytes, 'Order 1001'.codeUnits), 3);
      expect(count(bytes, [0x1D, 0x56, 0x01]), 3);
    });

    test('without a cutter the paper only feeds', () {
      final bytes = buildTextJobBytes(lines, printer(cut: false)).toList();
      expect(count(bytes, [0x1D, 0x56]), 0);
      expect(bytes.sublist(bytes.length - 3), [0x1B, 0x64, 4]);
    });

    test('the drawer pulse comes once, before the copies', () {
      final bytes = buildTextJobBytes(lines, printer(copies: 2, drawer: true)).toList();
      expect(count(bytes, [0x1B, 0x70, 0, 50, 250]), 1);
      expect(bytes.sublist(5, 10), [0x1B, 0x70, 0, 50, 250]);
    });

    test('large lines switch to double size and back', () {
      final bytes = buildTextJobBytes(lines, printer()).toList();
      expect(count(bytes, [0x1D, 0x21, 0x11]), greaterThan(0));
      expect(count(bytes, [0x1D, 0x21, 0x00]), greaterThan(0));
    });

    test('a picture job sends the raster and trims the empty bottom', () {
      final data = Uint8List(48 * 40);
      data[0] = 0xFF;
      final bitmap = Bitmap1(width: 384, height: 40, data: data);
      final bytes = buildImageJobBytes(bitmap, printer(paper: 58)).toList();
      expect(bytes.sublist(5, 8), [0x1B, 0x61, 0]);
      expect(bytes.sublist(8, 16), [0x1D, 0x76, 0x30, 0x00, 48, 0, 13, 0]);
      expect(bytes.sublist(bytes.length - 6), [0x1B, 0x64, 3, 0x1D, 0x56, 0x01]);
    });

    test('a picture job repeats for copies', () {
      final bitmap = Bitmap1.blank(576, 10);
      final bytes = buildImageJobBytes(bitmap, printer(copies: 2)).toList();
      expect(count(bytes, [0x1D, 0x76, 0x30, 0x00, 72, 0]), 2);
    });

    test('the paper widths match the builder helpers', () {
      expect(charsForPaper(printer(paper: 58).paperWidthMm), 32);
      expect(dotsForPaper(printer().paperWidthMm), 576);
    });
  });
}
