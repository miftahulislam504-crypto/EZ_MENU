import 'stock_models.dart';

/// Rules and wording of the stock screen. Pure Dart: no Flutter.

// ---------------------------------------------------------------------------
// Status
// ---------------------------------------------------------------------------

String stockStateLabel(String state) {
  switch (state) {
    case 'ok':
      return 'In stock';
    case 'low':
      return 'Running low';
    case 'out':
      return 'Out of stock';
    case 'untracked':
      return 'Not counted';
  }
  return state;
}

/// `success`, `warning`, `danger` or `neutral`.
String stockStateTone(String state) {
  switch (state) {
    case 'ok':
      return 'success';
    case 'low':
      return 'warning';
    case 'out':
      return 'danger';
  }
  return 'neutral';
}

/// How urgent a state is: out first, then low, then counted, then not counted.
int stockUrgency(String state) {
  switch (state) {
    case 'out':
      return 0;
    case 'low':
      return 1;
    case 'ok':
      return 2;
  }
  return 3;
}

/// The state of a count, the same rule as the database (`_stock_status`).
String stockStateFor(double? quantity, double? lowLevel) {
  if (quantity == null) return 'untracked';
  if (quantity <= 0) return 'out';
  if (lowLevel != null && quantity <= lowLevel) return 'low';
  return 'ok';
}

// ---------------------------------------------------------------------------
// Numbers
// ---------------------------------------------------------------------------

/// "12", "12.5", "1,250". Whole numbers show no decimals.
String formatQuantity(double? value) {
  if (value == null) return 'Not counted';
  final whole = value == value.roundToDouble();
  final text = whole ? value.round().abs().toString() : value.abs().toStringAsFixed(2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
  final parts = text.split('.');
  final grouped = parts.first.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',');
  final signed = value < 0 && grouped != '0' ? '-$grouped' : grouped;
  return parts.length > 1 ? '$signed.${parts[1]}' : signed;
}

/// The most a count can be.
const double maxStockCount = 99999999;

/// Reads what was typed in the count field. Null for an empty field (the dish is not counted).
double? parseCount(String text) {
  final cleaned = text.trim().replaceAll(',', '');
  if (cleaned.isEmpty) return null;
  return double.tryParse(cleaned);
}

/// The problem with a typed count, or null. An empty field is fine: it stops counting the dish.
String? validateCount(String? text) {
  final cleaned = (text ?? '').trim().replaceAll(',', '');
  if (cleaned.isEmpty) return null;
  final value = double.tryParse(cleaned);
  if (value == null || value.isNaN || value.isInfinite) return 'Enter a number, for example 12.';
  if (value < 0) return 'A count cannot be below zero.';
  if (value > maxStockCount) return 'That number is too large.';
  return null;
}

/// The problem with a typed low level, or null. An empty field removes the low level.
String? validateLowLevel(String? text) {
  final cleaned = (text ?? '').trim().replaceAll(',', '');
  if (cleaned.isEmpty) return null;
  final value = double.tryParse(cleaned);
  if (value == null || value.isNaN || value.isInfinite) return 'Enter a number, for example 5.';
  if (value < 0) return 'The low level cannot be below zero.';
  if (value > maxStockCount) return 'That number is too large.';
  return null;
}

// ---------------------------------------------------------------------------
// Filters and lists
// ---------------------------------------------------------------------------

/// The filters of the board: key and label.
const List<(String, String)> stockFilters = [
  ('all', 'All'),
  ('attention', 'Low or out'),
  ('out', 'Out'),
  ('untracked', 'Not counted'),
  ('closed', 'Closed by stock'),
];

/// The rows that match the search, the category and the filter, most urgent first, then by name.
List<StockRow> filterStock(
  List<StockRow> rows, {
  String filter = 'all',
  String query = '',
  String? categoryId,
}) {
  final q = query.trim().toLowerCase();
  final out = <StockRow>[];
  for (final r in rows) {
    if (categoryId != null && r.categoryId != categoryId) continue;
    switch (filter) {
      case 'attention':
        if (r.state != 'low' && r.state != 'out') continue;
      case 'out':
        if (r.state != 'out') continue;
      case 'untracked':
        if (r.state != 'untracked') continue;
      case 'closed':
        if (!r.closedByStock) continue;
    }
    if (q.isNotEmpty) {
      final hay = '${r.name} ${r.sku ?? ''} ${r.categoryName ?? ''}'.toLowerCase();
      if (!hay.contains(q)) continue;
    }
    out.add(r);
  }
  final indexed = [for (var i = 0; i < out.length; i++) (i, out[i])];
  indexed.sort((a, b) {
    final byState = stockUrgency(a.$2.state).compareTo(stockUrgency(b.$2.state));
    return byState != 0 ? byState : a.$1.compareTo(b.$1);
  });
  return [for (final e in indexed) e.$2];
}

/// How many dishes are in each state.
class StockSummary {
  const StockSummary({this.ok = 0, this.low = 0, this.out = 0, this.untracked = 0, this.closedByStock = 0});

  final int ok;
  final int low;
  final int out;
  final int untracked;
  final int closedByStock;

  int get counted => ok + low + out;
  int get total => counted + untracked;
}

StockSummary summarizeStock(List<StockRow> rows) {
  var ok = 0;
  var low = 0;
  var out = 0;
  var untracked = 0;
  var closed = 0;
  for (final r in rows) {
    switch (r.state) {
      case 'ok':
        ok++;
      case 'low':
        low++;
      case 'out':
        out++;
      default:
        untracked++;
    }
    if (r.closedByStock) closed++;
  }
  return StockSummary(ok: ok, low: low, out: out, untracked: untracked, closedByStock: closed);
}

// ---------------------------------------------------------------------------
// Wording
// ---------------------------------------------------------------------------

/// The banner above the board. Null when nobody outside owns stock.
String? stockOwnerNote(StockOwner? owner) {
  if (owner == null) return null;
  return 'Stock is owned by ${owner.name}. A count you type here is replaced at its next update, so use the other system to change counts.';
}

/// The second line of a dish row.
String stockLine(StockRow r) {
  if (!r.counted) {
    return r.lowLevel == null ? 'Not counted' : 'Not counted. Low level ${formatQuantity(r.lowLevel)}';
  }
  final low = r.lowLevel == null ? '' : ', low at ${formatQuantity(r.lowLevel)}';
  return '${formatQuantity(r.quantity)} left$low';
}

/// What the person should know about the dish being closed or open, or null.
String? stockClosedNote(StockRow r) {
  if (r.closedByStock) {
    return 'Closed automatically because the count reached zero. It reopens when the count is above zero.';
  }
  if (r.state == 'out' && !r.soldOut) {
    return 'The count is zero but the dish stays on sale, because it is not closed automatically.';
  }
  if (r.state == 'out' && r.soldOut) {
    return 'Sold out, closed by your staff. It stays closed until they reopen it.';
  }
  return null;
}

/// What happened to the dish because of a count.
String countToast(StockCountResult r) {
  final base = r.state == 'untracked' ? 'Dish is no longer counted' : 'Count saved';
  var text = base;
  if (r.action == 'closed') text = '$base. The dish was closed because stock reached zero';
  if (r.action == 'reopened') text = '$base. The dish was reopened';
  if (r.externalOwner) text = '$text. The other system replaces this count at its next update';
  return text;
}

/// "Updated 3 hours ago by the other system", for the detail sheet.
String stockSourceText(StockRow r) {
  switch (r.source) {
    case 'integration':
      return 'Counted by the other system';
    case 'manual':
      return 'Counted by hand';
  }
  return 'No count yet';
}
