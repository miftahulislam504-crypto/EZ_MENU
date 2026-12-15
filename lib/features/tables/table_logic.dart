import '../../core/logic/money.dart';
import '../kitchen/kitchen_logic.dart';
import 'table_models.dart';

/// Rules of the table board, the floor plan and the table bill that need no
/// screen. Pure Dart.

// ---- ordering and counting -------------------------------------------------------------------

/// Compares names so that "T2" comes before "T10".
int naturalCompare(String a, String b) {
  final ra = RegExp(r'(\d+)|(\D+)').allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final rb = RegExp(r'(\d+)|(\D+)').allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
  final n = ra.length < rb.length ? ra.length : rb.length;
  for (var i = 0; i < n; i++) {
    final x = ra[i];
    final y = rb[i];
    final nx = int.tryParse(x);
    final ny = int.tryParse(y);
    final c = (nx != null && ny != null) ? nx.compareTo(ny) : x.compareTo(y);
    if (c != 0) return c;
  }
  return ra.length.compareTo(rb.length);
}

class TableCounts {
  const TableCounts({
    this.available = 0,
    this.occupied = 0,
    this.billRequested = 0,
    this.cleaning = 0,
    this.reserved = 0,
  });

  final int available;
  final int occupied;
  final int billRequested;
  final int cleaning;
  final int reserved;

  int get total => available + occupied + billRequested + cleaning + reserved;

  /// Tables with guests, whether or not they asked for the bill.
  int get seated => occupied + billRequested;

  int of(String status) {
    switch (status) {
      case TableStatus.available:
        return available;
      case TableStatus.occupied:
        return occupied;
      case TableStatus.billRequested:
        return billRequested;
      case TableStatus.cleaning:
        return cleaning;
      case TableStatus.reserved:
        return reserved;
    }
    return 0;
  }
}

TableCounts countTables(Iterable<TableInfo> tables) {
  var a = 0, o = 0, b = 0, c = 0, r = 0;
  for (final t in tables) {
    switch (t.status) {
      case TableStatus.available:
        a++;
      case TableStatus.occupied:
        o++;
      case TableStatus.billRequested:
        b++;
      case TableStatus.cleaning:
        c++;
      case TableStatus.reserved:
        r++;
    }
  }
  return TableCounts(available: a, occupied: o, billRequested: b, cleaning: c, reserved: r);
}

/// What the board shows: a floor, a status, only my tables, a search.
class TableFilter {
  const TableFilter({this.floorId, this.status, this.mineOnly = false, this.query = ''});

  /// A floor id, [noFloor] for tables that are on no floor, or null for all.
  final String? floorId;
  final String? status;
  final bool mineOnly;
  final String query;

  static const String noFloor = '_none';

  bool get isActive => floorId != null || status != null || mineOnly || query.trim().isNotEmpty;

  TableFilter copyWith({
    Object? floorId = _same,
    Object? status = _same,
    bool? mineOnly,
    String? query,
  }) =>
      TableFilter(
        floorId: identical(floorId, _same) ? this.floorId : floorId as String?,
        status: identical(status, _same) ? this.status : status as String?,
        mineOnly: mineOnly ?? this.mineOnly,
        query: query ?? this.query,
      );
}

const Object _same = Object();

/// Tables that pass [filter]. [myTableIds] are the tables of the signed-in
/// waiter (assigned to them, or seated with them).
List<TableInfo> filterTables(
  Iterable<TableInfo> tables,
  TableFilter filter, {
  Set<String> myTableIds = const <String>{},
}) {
  final needle = filter.query.trim().toLowerCase();
  final out = <TableInfo>[
    for (final t in tables)
      if ((filter.floorId == null ||
              (filter.floorId == TableFilter.noFloor ? t.floorId == null : t.floorId == filter.floorId)) &&
          (filter.status == null || t.status == filter.status) &&
          (!filter.mineOnly || myTableIds.contains(t.id)) &&
          (needle.isEmpty ||
              t.name.toLowerCase().contains(needle) ||
              (t.session?.waiterName ?? '').toLowerCase().contains(needle) ||
              (t.manualNote ?? '').toLowerCase().contains(needle)))
        t,
  ];
  out.sort((a, b) => naturalCompare(a.name, b.name));
  return out;
}

/// Tables a waiter looks after: assigned to them by default, or with a sitting
/// that is theirs.
Set<String> myTableIds(Iterable<TableInfo> tables, String? userId) {
  if (userId == null) return <String>{};
  return {
    for (final t in tables)
      if (t.assignedWaiterId == userId || t.session?.waiterId == userId) t.id,
  };
}

/// Tables that need someone now: a request, a bill, or a dish ready to serve.
bool needsAttention(TableInfo t) =>
    t.hasRequest || t.status == TableStatus.billRequested || (t.session?.readyCount ?? 0) > 0;

/// The number on the Tables tab.
int tablesAttention(TableBoard board) => board.tables.where(needsAttention).length;

/// The tables that need someone, most urgent first (oldest request first).
List<TableInfo> attentionList(Iterable<TableInfo> tables) {
  final list = tables.where(needsAttention).toList();
  DateTime? oldest(TableInfo t) {
    DateTime? best;
    for (final r in t.requests) {
      final at = r.createdAt;
      if (at != null && (best == null || at.isBefore(best))) best = at;
    }
    return best ?? t.session?.billRequestedAt ?? t.since;
  }

  list.sort((a, b) {
    final x = oldest(a);
    final y = oldest(b);
    if (x == null && y == null) return naturalCompare(a.name, b.name);
    if (x == null) return 1;
    if (y == null) return -1;
    return x.compareTo(y);
  });
  return list;
}

enum AttentionKind { call, bill, ready }

/// One thing a table needs: a call, a bill request, or dishes ready to serve.
class AttentionRow {
  const AttentionRow({
    required this.tableName,
    required this.label,
    required this.kind,
    this.since,
    this.requestId,
    this.acknowledged = false,
    this.sessionId,
    this.isRequest = false,
  });

  final String tableName;
  final String label;
  final AttentionKind kind;
  final DateTime? since;

  /// The service request behind the row (null for a bill that was only marked
  /// on the sitting, or for ready dishes).
  final String? requestId;
  final bool acknowledged;
  final String? sessionId;
  final bool isRequest;
}

/// One row per open request, bill and ready order of the board's tables,
/// oldest first.
List<AttentionRow> attentionRows(Iterable<TableInfo> tables) {
  final rows = <AttentionRow>[];
  for (final t in tables) {
    for (final r in t.requests) {
      rows.add(AttentionRow(
        tableName: t.name,
        label: RequestKind.label(r.kind),
        kind: r.isBill ? AttentionKind.bill : AttentionKind.call,
        since: r.createdAt,
        requestId: r.id,
        acknowledged: r.acknowledged,
        sessionId: t.session?.id,
        isRequest: true,
      ));
    }
    final s = t.session;
    if (s != null && t.status == TableStatus.billRequested && t.requests.every((r) => !r.isBill)) {
      rows.add(AttentionRow(
        tableName: t.name,
        label: 'Bill requested',
        kind: AttentionKind.bill,
        since: s.billRequestedAt,
        sessionId: s.id,
      ));
    }
    if (s != null && s.readyCount > 0) {
      rows.add(AttentionRow(
        tableName: t.name,
        label: s.readyCount == 1 ? '1 order ready to serve' : '${s.readyCount} orders ready to serve',
        kind: AttentionKind.ready,
        sessionId: s.id,
      ));
    }
  }
  rows.sort((a, b) {
    final x = a.since;
    final y = b.since;
    if (x == null && y == null) return 0;
    if (x == null) return 1;
    if (y == null) return -1;
    return x.compareTo(y);
  });
  return rows;
}

/// A short line under the table name.
String tableSubtitle(TableInfo t, DateTime now, {String currency = 'BDT'}) {
  switch (t.status) {
    case TableStatus.occupied:
    case TableStatus.billRequested:
      final s = t.session;
      final parts = <String>[
        if (s?.guests != null) (s!.guests == 1 ? '1 guest' : '${s.guests} guests'),
        if (t.since != null) elapsedText(minutesSince(t.since, now)),
      ];
      return parts.join(' - ');
    case TableStatus.reserved:
      final at = t.reservedFor;
      final note = t.manualNote;
      if (at != null && note != null) return '${scheduledText(at)} - $note';
      if (at != null) return scheduledText(at);
      return note ?? 'Held';
    case TableStatus.cleaning:
      return 'Being cleaned';
  }
  final seats = t.capacity;
  return seats == null ? '' : (seats == 1 ? '1 seat' : '$seats seats');
}

/// Tables that may take guests moved from another table (free ones only).
List<TableInfo> transferTargets(Iterable<TableInfo> tables, {Iterable<String> exclude = const <String>[]}) {
  final skip = exclude.toSet();
  return [
    for (final t in tables)
      if (t.status == TableStatus.available && !skip.contains(t.id)) t,
  ]..sort((a, b) => naturalCompare(a.name, b.name));
}

/// Tables that can join a sitting: a free table, or one with its own sitting
/// (its bill joins this one).
List<TableInfo> mergeTargets(Iterable<TableInfo> tables, {Iterable<String> exclude = const <String>[]}) {
  final skip = exclude.toSet();
  return [
    for (final t in tables)
      if (!skip.contains(t.id) &&
          (t.status == TableStatus.available ||
              t.status == TableStatus.occupied ||
              t.status == TableStatus.billRequested))
        t,
  ]..sort((a, b) => naturalCompare(a.name, b.name));
}

// ---- the bill ---------------------------------------------------------------------------------------

/// Orders of the sitting that still have something to pay.
List<SessionOrder> ordersWithDue(SessionView view) => [
      for (final o in view.orders)
        if (o.due > 0.004 && o.status != 'completed' && o.status != 'pending_payment') o,
    ];

/// Dishes that can be chosen for a split by item: not paid yet, on an order
/// that can still be paid.
List<SessionItem> payableItems(SessionView view) => [
      for (final o in ordersWithDue(view))
        for (final i in o.items)
          if (!i.settled) i,
    ];

/// Why the table cannot be cleared yet, or null when it can.
String? closeBlocker(SessionView view) {
  final open = view.orders.where(
    (o) => o.status != 'completed' && o.status != 'cancelled' && o.status != 'rejected',
  );
  if (open.isEmpty) return null;
  final n = open.length;
  return n == 1
      ? '1 order is still open. Finish or cancel it first.'
      : '$n orders are still open. Finish or cancel them first.';
}

/// Whether payment can be taken: the sitting is open and something is due.
bool canTakePayment(SessionView view) => view.session.isOpen && view.money.due > 0.004;

/// Splits [total] into [parts] equal shares to the paisa. The first shares
/// carry the extra paisa, so the shares always add up to [total] exactly.
List<double> equalShares(double total, int parts) {
  if (parts < 1) return const <double>[];
  final cents = (total * 100).round();
  final base = cents ~/ parts;
  final extra = cents - base * parts;
  return [for (var i = 0; i < parts; i++) (base + (i < extra ? 1 : 0)) / 100];
}

/// "Table 4" or "Tables 4 and 5" or "Tables 4, 5 and 6".
String tablesTitle(Iterable<String> names) {
  final list = names.toList();
  if (list.isEmpty) return 'Table';
  if (list.length == 1) return 'Table ${list.first}';
  final head = list.sublist(0, list.length - 1).join(', ');
  return 'Tables $head and ${list.last}';
}

/// "Seated just now" or "Seated 45 min ago".
String seatedText(DateTime? since, DateTime now) {
  if (since == null) return '';
  final minutes = minutesSince(since, now);
  if (minutes <= 0) return 'Seated just now';
  return 'Seated ${elapsedText(minutes)} ago';
}

String moneyText(num value, String currency) => formatMoney(value, currency: currency);

/// The next time the clock shows [hour]:[minute]: today when that is still to
/// come, otherwise tomorrow. Used to hold a table "for 7:30 pm".
DateTime nextClockTime(int hour, int minute, DateTime now) {
  final today = DateTime(now.year, now.month, now.day, hour, minute);
  return today.isAfter(now) ? today : today.add(const Duration(days: 1));
}

// ---- floor plan ------------------------------------------------------------------------------------

/// Where one table stands on the plan, while it is being edited.
class Placement {
  const Placement({this.floorId, this.x, this.y, this.w = 1, this.h = 1, this.shape = 'square'});

  final String? floorId;
  final int? x;
  final int? y;
  final int w;
  final int h;

  /// square, round or wide.
  final String shape;

  bool get isPlaced => floorId != null && x != null && y != null;

  Placement copyWith({String? floorId, int? x, int? y, int? w, int? h, String? shape}) => Placement(
        floorId: floorId ?? this.floorId,
        x: x ?? this.x,
        y: y ?? this.y,
        w: w ?? this.w,
        h: h ?? this.h,
        shape: shape ?? this.shape,
      );

  /// The same table taken off the plan.
  Placement removed() => Placement(w: w, h: h, shape: shape);

  @override
  bool operator ==(Object other) =>
      other is Placement &&
      other.floorId == floorId &&
      other.x == x &&
      other.y == y &&
      other.w == w &&
      other.h == h &&
      other.shape == shape;

  @override
  int get hashCode => Object.hash(floorId, x, y, w, h, shape);
}

Placement placementOf(TableInfo t) => Placement(
      floorId: t.floorId != null && t.posX != null && t.posY != null ? t.floorId : null,
      x: t.floorId != null ? t.posX : null,
      y: t.floorId != null ? t.posY : null,
      w: t.spanW,
      h: t.spanH,
      shape: t.shape,
    );

Map<String, Placement> placementsOf(Iterable<TableInfo> tables) => {
      for (final t in tables) t.id: placementOf(t),
    };

bool _overlap(Placement a, Placement b) =>
    a.x! < b.x! + b.w && b.x! < a.x! + a.w && a.y! < b.y! + b.h && b.y! < a.y! + a.h;

/// Whether [p] lies inside the grid of [floor].
bool fitsOnFloor(FloorInfo floor, Placement p) =>
    p.isPlaced &&
    p.x! >= 0 &&
    p.y! >= 0 &&
    p.w >= 1 &&
    p.h >= 1 &&
    p.x! + p.w <= floor.gridCols &&
    p.y! + p.h <= floor.gridRows;

/// The id of another table that [p] would overlap on the same floor, or null.
String? overlapWith(Map<String, Placement> all, String tableId, Placement p) {
  if (!p.isPlaced) return null;
  for (final e in all.entries) {
    if (e.key == tableId) continue;
    final o = e.value;
    if (!o.isPlaced || o.floorId != p.floorId) continue;
    if (_overlap(p, o)) return e.key;
  }
  return null;
}

/// Whether [p] is a valid place for [tableId]: inside the floor, on no other
/// table.
bool canPlace(Map<String, Placement> all, FloorInfo floor, String tableId, Placement p) =>
    fitsOnFloor(floor, p) && overlapWith(all, tableId, p) == null;

/// The first free cell (left to right, top to bottom) that fits a table of
/// [w] by [h] cells, or null when the floor is full.
({int x, int y})? firstFreeCell(
  Map<String, Placement> all,
  FloorInfo floor, {
  int w = 1,
  int h = 1,
  String? ignore,
}) {
  for (var y = 0; y + h <= floor.gridRows; y++) {
    for (var x = 0; x + w <= floor.gridCols; x++) {
      final candidate = Placement(floorId: floor.id, x: x, y: y, w: w, h: h);
      if (overlapWith(all, ignore ?? '', candidate) == null) return (x: x, y: y);
    }
  }
  return null;
}

/// The smallest grid a floor can shrink to without leaving a table outside it.
({int cols, int rows}) floorMinSize(Iterable<TableInfo> tables, String floorId) {
  var cols = 4;
  var rows = 3;
  for (final t in tables) {
    final p = placementOf(t);
    if (!p.isPlaced || p.floorId != floorId) continue;
    if (p.x! + p.w > cols) cols = p.x! + p.w;
    if (p.y! + p.h > rows) rows = p.y! + p.h;
  }
  return (cols: cols, rows: rows);
}

/// The body for `save_floor_layout`: one entry per table.
List<Map<String, dynamic>> layoutPayload(Map<String, Placement> placements) => [
      for (final e in placements.entries)
        {
          'table_id': e.key,
          'floor_id': e.value.floorId,
          'pos_x': e.value.x,
          'pos_y': e.value.y,
          'span_w': e.value.w,
          'span_h': e.value.h,
          'shape': e.value.shape,
        },
    ];

/// Tables whose place differs from what is saved.
Set<String> changedPlacements(Map<String, Placement> saved, Map<String, Placement> edited) => {
      for (final e in edited.entries)
        if (saved[e.key] != e.value) e.key,
    };

/// The size a shape starts with: a wide table covers two cells across.
Placement withShape(Placement p, String shape) {
  switch (shape) {
    case 'wide':
      return p.copyWith(shape: shape, w: p.w < 2 ? 2 : p.w, h: 1);
    case 'round':
    case 'square':
      final side = p.w > p.h ? p.w : p.h;
      return p.copyWith(shape: shape, w: p.w == 1 && p.h == 1 ? 1 : side, h: p.w == 1 && p.h == 1 ? 1 : side);
  }
  return p;
}
