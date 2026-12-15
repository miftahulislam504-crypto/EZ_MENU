import '../../core/utils/json_utils.dart';
import '../ordering/order_labels.dart';
import 'escpos_builder.dart';
import 'printing_logic.dart';

/// What goes on a ticket, as a list of styled lines. The same lines are drawn
/// as a picture (so Bangla shapes correctly) or flattened to plain text for
/// printers in text mode. Pure Dart.

enum TicketAlign { left, center, right }

enum TicketLineKind { text, row, item, divider, gap }

/// One line (or block) of a ticket.
class TicketLine {
  const TicketLine(
    this.text, {
    this.align = TicketAlign.left,
    this.bold = false,
    this.large = false,
    this.muted = false,
  })  : kind = TicketLineKind.text,
        right = '',
        quantity = '',
        details = const <String>[],
        solid = false,
        units = 1;

  /// Two texts on one line: [left] at the left edge, [right] at the right edge.
  const TicketLine.row(String left, this.right, {this.bold = false, this.muted = false})
      : kind = TicketLineKind.row,
        text = left,
        align = TicketAlign.left,
        large = false,
        quantity = '',
        details = const <String>[],
        solid = false,
        units = 1;

  /// A dish: [quantity] such as `2 x`, its [name], an optional amount at the
  /// right edge and the lines under it.
  const TicketLine.item({
    required this.quantity,
    required String name,
    this.right = '',
    this.details = const <String>[],
    this.bold = true,
  })  : kind = TicketLineKind.item,
        text = name,
        align = TicketAlign.left,
        large = false,
        muted = false,
        solid = false,
        units = 1;

  const TicketLine.divider({this.solid = false})
      : kind = TicketLineKind.divider,
        text = '',
        align = TicketAlign.left,
        bold = false,
        large = false,
        muted = false,
        right = '',
        quantity = '',
        details = const <String>[],
        units = 1;

  const TicketLine.gap([this.units = 1])
      : kind = TicketLineKind.gap,
        text = '',
        align = TicketAlign.left,
        bold = false,
        large = false,
        muted = false,
        right = '',
        quantity = '',
        details = const <String>[],
        solid = false;

  final TicketLineKind kind;
  final String text;
  final String right;
  final String quantity;
  final List<String> details;
  final TicketAlign align;
  final bool bold;
  final bool large;
  final bool muted;
  final bool solid;
  final int units;

  @override
  bool operator ==(Object other) =>
      other is TicketLine &&
      other.kind == kind &&
      other.text == text &&
      other.right == right &&
      other.quantity == quantity &&
      _sameList(other.details, details) &&
      other.align == align &&
      other.bold == bold &&
      other.large == large &&
      other.muted == muted &&
      other.solid == solid &&
      other.units == units;

  @override
  int get hashCode => Object.hash(kind, text, right, quantity, Object.hashAll(details), align, bold, large, muted, solid, units);

  @override
  String toString() => 'TicketLine(${kind.name}, "$text")';
}

bool _sameList(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

// ---- small helpers ---------------------------------------------------------------------------

const List<String> _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

/// `7:15 pm`.
String ticketClock(DateTime time) {
  final t = time.toLocal();
  final h12 = t.hour % 12 == 0 ? 12 : t.hour % 12;
  final mm = t.minute.toString().padLeft(2, '0');
  return '$h12:$mm ${t.hour < 12 ? 'am' : 'pm'}';
}

/// `7:30 pm` on the same day as [reference], otherwise `Dec 11, 7:30 pm`.
String ticketWhen(DateTime time, DateTime reference) {
  final t = time.toLocal();
  final r = reference.toLocal();
  final sameDay = t.year == r.year && t.month == r.month && t.day == r.day;
  return sameDay ? ticketClock(t) : '${_months[t.month - 1]} ${t.day}, ${ticketClock(t)}';
}

/// A name in the language(s) of the ticket. With [bangla] both names print
/// (English first); without it only the English one, or the Bangla one when
/// that is all there is.
String ticketName(String? en, String? bn, {required bool bangla}) {
  final e = en?.trim() ?? '';
  final b = bn?.trim() ?? '';
  if (bangla) {
    if (e.isNotEmpty && b.isNotEmpty && e != b) return '$e / $b';
    return e.isNotEmpty ? e : b;
  }
  return e.isNotEmpty ? e : b;
}

String _eventTag(String? event) {
  switch (event) {
    case 'accepted':
      return 'New order';
    case 'ready':
      return 'Order ready';
    case 'completed':
      return 'Order completed';
    case 'payment':
      return 'Payment received';
    case 'manual':
      return 'Reprint';
  }
  return 'Kitchen ticket';
}

DateTime? _time(Object? raw) => raw is String ? DateTime.tryParse(raw)?.toLocal() : null;

// ---- the tickets -----------------------------------------------------------------------------

/// The kitchen ticket of a `kitchen_ticket` job. [payload] is the snapshot the
/// database stored; [bangla] says whether Bangla names can be drawn (picture
/// mode). It carries no prices.
List<TicketLine> kitchenTicketLines(
  Map<String, dynamic> payload, {
  bool bangla = true,
  DateTime? printedAt,
}) {
  final now = printedAt ?? DateTime.now();
  final lines = <TicketLine>[];
  lines.add(TicketLine(_eventTag(payload.str('event')), align: TicketAlign.center, muted: true));

  final station = payload.str('station_name');
  if (station != null) {
    lines.add(TicketLine(station, align: TicketAlign.center, bold: true, large: true));
  }
  final type = payload.str('order_type');
  final table = payload.str('table_name');
  final heading = type == 'dine_in' && table != null ? 'Table $table' : orderTypeLabel(type, bangla: false);
  lines.add(TicketLine(heading, align: TicketAlign.center, bold: true, large: true));
  final orderNo = payload.str('order_no');
  if (orderNo != null) {
    lines.add(TicketLine('Order $orderNo', align: TicketAlign.center, bold: true, large: true));
  }
  if (payload.boolean('priority')) {
    lines.add(const TicketLine('Priority order', align: TicketAlign.center, bold: true));
  }
  final scheduled = _time(payload['scheduled_for']);
  if (scheduled != null) {
    lines.add(TicketLine('For ${ticketWhen(scheduled, now)}', align: TicketAlign.center, bold: true));
  }
  final customer = payload.str('customer');
  if (customer != null) {
    lines.add(TicketLine('Customer: $customer', align: TicketAlign.center));
  }
  lines.add(const TicketLine.divider());

  final note = payload.str('note');
  if (note != null) {
    lines.add(TicketLine('Order note: $note', bold: true));
    lines.add(const TicketLine.divider());
  }

  final items = payload.mapList('items');
  if (items.isEmpty) {
    lines.add(const TicketLine('No dishes on this ticket.', align: TicketAlign.center));
  }
  for (final item in items) {
    final name = ticketName(item.str('name_en'), item.str('name_bn'), bangla: bangla);
    final quantity = item.integer('quantity', fallback: 1);
    final details = <String>[];
    for (final option in item.mapList('options')) {
      final text = ticketName(option.str('name_en'), option.str('name_bn'), bangla: bangla);
      if (text.isNotEmpty) details.add(text);
    }
    final itemNote = item.str('note');
    if (itemNote != null) details.add('Note: $itemNote');
    lines.add(TicketLine.item(
      quantity: '$quantity x',
      name: item.boolean('is_addition') ? '${name.isEmpty ? 'Dish' : name} (added)' : (name.isEmpty ? 'Dish' : name),
      details: details,
    ));
  }

  lines.add(const TicketLine.divider());
  final placed = _time(payload['placed_at']);
  final footer = <String>[
    if (placed != null) 'Placed ${ticketClock(placed)}',
    'Printed ${ticketClock(now)}',
  ];
  lines.add(TicketLine(footer.join(', '), align: TicketAlign.center, muted: true));
  lines.add(const TicketLine.gap(2));
  return lines;
}

/// The page that proves a printer works: paper width, a ruler as wide as the
/// line, styles and, in picture mode, Bangla.
List<TicketLine> testPageLines(
  Map<String, dynamic> payload, {
  required int chars,
  bool bangla = true,
  DateTime? printedAt,
}) {
  final now = printedAt ?? DateTime.now();
  final width = chars < 8 ? 8 : chars;
  final paper = payload.integer('paper_width_mm', fallback: 80);
  final ruler = StringBuffer();
  for (var i = 0; i < width; i++) {
    ruler.write((i + 1) % 10);
  }
  final kind = payload.str('printer_kind');
  final connection = payload.str('connection');
  return [
    const TicketLine('Printer test', align: TicketAlign.center, bold: true, large: true),
    TicketLine(payload.str('printer_name') ?? 'Printer', align: TicketAlign.center, bold: true),
    TicketLine(
      [
        if (kind != null) printerKindLabel(kind),
        if (connection != null) connectionShortLabel(connection),
      ].join(', '),
      align: TicketAlign.center,
      muted: true,
    ),
    const TicketLine.divider(),
    TicketLine('Paper: $paper mm, $width characters per line'),
    TicketLine('Mode: ${payload.str('render_mode') == 'text' ? 'Text' : 'Picture'}'),
    TicketLine(ruler.toString()),
    TicketLine.row('Left side', 'Right side'),
    const TicketLine('Bold text', bold: true),
    const TicketLine('Large text', large: true, bold: true),
    if (bangla)
      const TicketLine('Bangla check: বাংলা লেখা')
    else
      const TicketLine('Bangla letters need picture mode.'),
    const TicketLine.divider(),
    const TicketLine('If you can read every line above, the printer is set up correctly.'),
    TicketLine('Printed ${ticketClock(now)}', align: TicketAlign.center, muted: true),
    const TicketLine.gap(2),
  ];
}

/// The lines of a print job by its kind. A receipt job is drawn from the order
/// (see receipt_lines.dart), so it gives no lines here.
List<TicketLine> jobTicketLines(
  String kind,
  Map<String, dynamic> payload, {
  required int paperWidthMm,
  required bool bangla,
  DateTime? printedAt,
}) {
  switch (kind) {
    case 'kitchen_ticket':
      return kitchenTicketLines(payload, bangla: bangla, printedAt: printedAt);
    case 'test':
      return testPageLines(payload, chars: charsForPaper(paperWidthMm), bangla: bangla, printedAt: printedAt);
  }
  return const <TicketLine>[];
}

// ---- text mode -------------------------------------------------------------------------------

/// Breaks [text] into lines of at most [width] characters at spaces; a word
/// longer than the line is cut. Lines after the first start with [hanging]
/// spaces. New lines in [text] are kept.
List<String> wrapWords(String text, int width, {int hanging = 0}) {
  final w = width < 4 ? 4 : width;
  final indent = hanging.clamp(0, w - 2);
  final out = <String>[];
  for (final paragraph in text.split('\n')) {
    final words = paragraph.split(RegExp(r'\s+')).where((x) => x.isNotEmpty).toList();
    if (words.isEmpty) {
      out.add('');
      continue;
    }
    var current = '';
    var first = true;
    int limit() => first ? w : w - indent;
    String prefix() => first ? '' : ' ' * indent;
    for (var word in words) {
      while (word.length > limit()) {
        if (current.isNotEmpty) {
          out.add('${prefix()}$current');
          first = false;
          current = '';
          continue;
        }
        final cut = limit();
        out.add('${prefix()}${word.substring(0, cut)}');
        first = false;
        word = word.substring(cut);
      }
      if (word.isEmpty) continue;
      if (current.isEmpty) {
        current = word;
      } else if (current.length + 1 + word.length <= limit()) {
        current = '$current $word';
      } else {
        out.add('${prefix()}$current');
        first = false;
        current = word;
      }
    }
    if (current.isNotEmpty) out.add('${prefix()}$current');
  }
  return out;
}

/// [left] and [right] on one line of [width] characters, or null when they do
/// not fit together with a space between.
String? padColumns(String left, String right, int width) {
  final gap = width - left.length - right.length;
  if (gap < 1) return null;
  return '$left${' ' * gap}$right';
}

/// Turns tickets lines into plain text lines for a printer in text mode:
/// every line is made safe for the printer font, wrapped to [chars] (half as
/// many for large text), rows are padded, dividers filled, items and their
/// details laid out with a hanging indent.
List<TicketLine> flattenForText(List<TicketLine> lines, int chars) {
  final out = <TicketLine>[];
  void add(String text, TicketLine from, {int? limit, int hanging = 0, TicketAlign? align}) {
    for (final part in wrapWords(text, limit ?? (from.large ? chars ~/ 2 : chars), hanging: hanging)) {
      out.add(TicketLine(
        part,
        align: align ?? from.align,
        bold: from.bold,
        large: from.large,
        muted: from.muted,
      ));
    }
  }

  for (final line in lines) {
    switch (line.kind) {
      case TicketLineKind.text:
        add(printerSafeText(line.text), line);
      case TicketLineKind.divider:
        out.add(TicketLine(('-' * chars), align: TicketAlign.left));
      case TicketLineKind.gap:
        for (var i = 0; i < line.units; i++) {
          out.add(const TicketLine(''));
        }
      case TicketLineKind.row:
        final left = printerSafeText(line.text);
        final right = printerSafeText(line.right);
        final joined = padColumns(left, right, chars);
        if (joined != null) {
          out.add(TicketLine(joined, bold: line.bold, muted: line.muted));
        } else {
          add(left, line);
          out.add(TicketLine(right.length > chars ? right.substring(0, chars) : right.padLeft(chars),
              bold: line.bold, muted: line.muted));
        }
      case TicketLineKind.item:
        final qty = printerSafeText(line.quantity);
        final lead = qty.isEmpty ? '' : '$qty ';
        final name = printerSafeText(line.text);
        final amount = printerSafeText(line.right);
        final inline = amount.isNotEmpty && chars - amount.length - 1 >= 8;
        final parts = wrapWords('$lead$name', inline ? chars - amount.length - 1 : chars, hanging: lead.length);
        for (var i = 0; i < parts.length; i++) {
          var text = parts[i];
          if (i == 0 && inline) text = padColumns(text, amount, chars) ?? text;
          out.add(TicketLine(text, bold: line.bold));
        }
        if (amount.isNotEmpty && !inline) {
          out.add(TicketLine(amount.length > chars ? amount.substring(0, chars) : amount.padLeft(chars), bold: line.bold));
        }
        for (final detail in line.details) {
          for (final part in wrapWords('- ${printerSafeText(detail)}', chars - 2, hanging: 2)) {
            out.add(TicketLine('  $part'));
          }
        }
    }
  }
  return out;
}

/// True when some text of [lines] has letters that text mode would print as
/// `?` (Bangla names, for example).
bool hasUnprintableText(List<TicketLine> lines) {
  for (final line in lines) {
    if (!isPrinterTextSafe(line.text) ||
        !isPrinterTextSafe(line.right) ||
        !isPrinterTextSafe(line.quantity) ||
        line.details.any((d) => !isPrinterTextSafe(d))) {
      return true;
    }
  }
  return false;
}
