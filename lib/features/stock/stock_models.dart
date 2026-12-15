import '../../core/utils/json_utils.dart';

/// Models of the stock screen. They read the JSON of `get_stock_board`, `set_stock_level` and
/// `set_stock_low_level`, and ignore rows that do not parse.

/// The error code of a function that answers `{error: ...}`, or null.
String? stockErrorCode(Object? raw) {
  if (raw is! Map) return null;
  final error = raw['error'];
  return error is String && error.isNotEmpty ? error : null;
}

String stockErrorText(String code) {
  switch (code) {
    case 'not_allowed':
      return 'You do not have permission to see stock for this branch.';
  }
  return 'Something went wrong. Try again.';
}

/// The system that owns stock counts, when one does.
class StockOwner {
  const StockOwner({required this.connectionId, required this.name, required this.provider});

  final String connectionId;
  final String name;
  final String provider;

  static StockOwner? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('connection_id');
    if (id == null) return null;
    return StockOwner(connectionId: id, name: j.str('name') ?? 'the other system', provider: j.str('provider') ?? '');
  }
}

/// One dish on the board of a branch.
class StockRow {
  const StockRow({
    required this.id,
    required this.name,
    this.sku,
    this.categoryId,
    this.categoryName,
    this.quantity,
    this.lowLevel,
    this.state = 'untracked',
    this.closedByStock = false,
    this.source,
    this.updatedAt,
    this.soldOut = false,
  });

  final String id;
  final String name;
  final String? sku;
  final String? categoryId;
  final String? categoryName;

  /// Null when the dish is not counted.
  final double? quantity;
  final double? lowLevel;

  /// `ok`, `low`, `out` or `untracked`.
  final String state;

  /// The dish was closed by the system because the count reached zero.
  final bool closedByStock;

  /// `integration` or `manual`; null when there is no count.
  final String? source;
  final DateTime? updatedAt;

  /// The dish cannot be ordered at this branch right now, for any reason.
  final bool soldOut;

  bool get counted => quantity != null;

  static StockRow? tryParse(Object? raw) {
    if (raw is! Map) return null;
    final j = Map<String, dynamic>.from(raw);
    final id = j.str('id');
    if (id == null) return null;
    return StockRow(
      id: id,
      name: j.str('name_en') ?? j.str('name_bn') ?? 'Dish',
      sku: j.str('sku'),
      categoryId: j.str('category_id'),
      categoryName: j.str('category_name_en') ?? j.str('category_name_bn'),
      quantity: j.numberOrNull('quantity'),
      lowLevel: j.numberOrNull('low_level'),
      state: j.str('status') ?? 'untracked',
      closedByStock: j.boolean('closed_by_stock'),
      source: j.str('source'),
      updatedAt: j.date('updated_at'),
      soldOut: j.boolean('sold_out'),
    );
  }
}

/// The answer of `get_stock_board`.
class StockBoard {
  const StockBoard({required this.items, this.owner, this.canEdit = false});

  final List<StockRow> items;
  final StockOwner? owner;
  final bool canEdit;

  static StockBoard? tryParse(Object? raw) {
    if (raw is! Map || stockErrorCode(raw) != null) return null;
    final j = Map<String, dynamic>.from(raw);
    return StockBoard(
      items: [for (final r in j.mapList('items')) ?StockRow.tryParse(r)],
      owner: StockOwner.tryParse(j['stock_owner']),
      canEdit: j.boolean('can_edit'),
    );
  }
}

/// The answer of `set_stock_level`.
class StockCountResult {
  const StockCountResult({this.state = 'untracked', this.action = 'none', this.externalOwner = false});

  final String state;

  /// `closed`, `reopened` or `none`: what happened to the dish because of the count.
  final String action;

  /// Another system owns stock, so this count is replaced at its next update.
  final bool externalOwner;

  static StockCountResult tryParse(Object? raw) {
    if (raw is! Map) return const StockCountResult();
    final j = Map<String, dynamic>.from(raw);
    return StockCountResult(
      state: j.str('status') ?? 'untracked',
      action: j.str('action') ?? 'none',
      externalOwner: j.boolean('external_owner'),
    );
  }
}
