import '../../core/logic/csv_codec.dart';
import '../campaigns/campaign_logic.dart' show formatDateTime;
import 'integration_models.dart';

/// Rules and wording of the integration screens. Pure Dart: no Flutter, so every sentence a person
/// reads on these screens is covered by a unit test.

// ---------------------------------------------------------------------------
// Systems
// ---------------------------------------------------------------------------

/// The kind of system a connection talks to.
class ProviderKind {
  const ProviderKind({required this.key, required this.label, required this.hint});

  final String key;
  final String label;
  final String hint;
}

const List<ProviderKind> providerKinds = [
  ProviderKind(
    key: 'ez_pos',
    label: 'EZ POS',
    hint: 'Sends finished orders, payments and invoices to your point of sale, and can take dish prices from it.',
  ),
  ProviderKind(
    key: 'ez_erp',
    label: 'EZ ERP',
    hint: 'Sends sales, tax and invoice data for accounting and reports, and can take stock counts from it.',
  ),
  ProviderKind(
    key: 'webhook',
    label: 'Custom webhook',
    hint: 'Sends the same messages to any web address that can receive them. For your own software.',
  ),
];

String providerLabel(String key) {
  for (final p in providerKinds) {
    if (p.key == key) return p.label;
  }
  return 'Other system';
}

String providerHint(String key) {
  for (final p in providerKinds) {
    if (p.key == key) return p.hint;
  }
  return '';
}

// ---------------------------------------------------------------------------
// Status and health
// ---------------------------------------------------------------------------

String statusLabel(String status) {
  switch (status) {
    case 'connected':
      return 'On';
    case 'paused':
      return 'Paused';
    case 'error':
      return 'Stopped by errors';
    case 'draft':
      return 'Not switched on';
  }
  return status;
}

/// The label of the health pill.
String healthLabel(String health) {
  switch (health) {
    case 'healthy':
      return 'Working';
    case 'attention':
      return 'Needs attention';
    case 'error':
      return 'Error';
    case 'paused':
      return 'Paused';
    case 'draft':
      return 'Not switched on';
  }
  return health;
}

/// `success`, `warning`, `danger` or `neutral`.
String healthTone(String health) {
  switch (health) {
    case 'healthy':
      return 'success';
    case 'attention':
      return 'warning';
    case 'error':
      return 'danger';
  }
  return 'neutral';
}

/// "just now", "5 minutes ago", "3 hours ago", "2 days ago", then the date.
String timeAgo(DateTime? at, DateTime now) {
  if (at == null) return 'never';
  final diff = now.difference(at);
  if (diff.isNegative || diff.inSeconds < 45) return 'just now';
  if (diff.inMinutes < 60) {
    final m = diff.inMinutes < 1 ? 1 : diff.inMinutes;
    return m == 1 ? '1 minute ago' : '$m minutes ago';
  }
  if (diff.inHours < 24) {
    final h = diff.inHours;
    return h == 1 ? '1 hour ago' : '$h hours ago';
  }
  if (diff.inDays < 7) {
    final d = diff.inDays;
    return d == 1 ? '1 day ago' : '$d days ago';
  }
  return formatDateTime(at);
}

String _plural(int n, String one, [String? many]) => n == 1 ? '$n $one' : '$n ${many ?? '${one}s'}';

/// One sentence under the name of a connection in the list.
String healthSentence(Integration c, DateTime now) {
  switch (c.health) {
    case 'draft':
      return 'Finish the setup, then switch it on. Nothing is sent yet.';
    case 'paused':
      final waiting = c.counts.pending;
      return waiting > 0
          ? 'Paused. ${_plural(waiting, 'event is', 'events are')} waiting and will be sent when you switch it back on.'
          : 'Paused. Nothing is sent until you switch it back on.';
    case 'error':
      return 'Stopped after ${_plural(c.consecutiveFailures, 'failed try', 'failed tries')} in a row. '
          'Fix the cause, then retry the failed events.';
    case 'attention':
      final parts = <String>[];
      if (c.counts.failed > 0) parts.add('${c.counts.failed} failed');
      if (c.counts.skipped > 0) parts.add('${c.counts.skipped} skipped');
      if (c.consecutiveFailures > 0 && parts.isEmpty) {
        parts.add('${_plural(c.consecutiveFailures, 'failed try', 'failed tries')} in a row');
      }
      return '${parts.join(' and ')}. Open the connection to see why.';
  }
  if (c.lastSuccessAt == null) {
    return c.counts.pending > 0 ? '${_plural(c.counts.pending, 'event is', 'events are')} waiting to be sent.' : 'On. Nothing sent yet.';
  }
  return 'Last sent ${timeAgo(c.lastSuccessAt, now)}.';
}

/// What must be done before a connection can be switched on. Empty when it is ready. The same rules
/// as `set_integration_status`.
List<String> connectChecklist(IntegrationDetail d) {
  final c = d.connection;
  final out = <String>[];
  final pushes = c.pushOrders || c.pushPayments || c.pushInvoices || c.pushCancellations;
  final hasUrl = c.baseUrl != null && c.baseUrl!.trim().isNotEmpty;
  if (!hasUrl && pushes) {
    out.add('Add the web address of the other system, or switch off everything that is sent.');
  }
  if (hasUrl && !(d.hasApiKey || d.hasSigningSecret)) {
    out.add('Save an API key or a signing secret.');
  }
  if ((c.externalPrices || c.externalStock) && !c.hasInboundKey) {
    out.add('Create an inbound key, because the other system sends prices or stock.');
  }
  if (d.branchesMapped == 0 && pushes) {
    out.add('Link at least one branch. Orders of a branch that is not linked are held back.');
  }
  return out;
}

/// The checklist lines that block switching on (the last one only warns).
bool checklistBlocks(String line) => !line.startsWith('Link at least one branch');

// ---------------------------------------------------------------------------
// Who owns what
// ---------------------------------------------------------------------------

String priceOwnerLabel(String master) => master == 'external' ? 'The other system' : 'EZ Menu';

String priceOwnerExplain(String master) {
  if (master == 'external') {
    return 'The other system sets dish prices. EZ Menu accepts a new price for a linked dish and keeps a log of every change. '
        'Do not edit linked prices here, the next update from the other system would replace them.';
  }
  return 'You set dish prices in EZ Menu. Prices sent by the other system are refused, with a clear reason, so nothing is overwritten by surprise.';
}

String stockOwnerLabel(String master) => master == 'external' ? 'The other system' : 'Nobody';

String stockOwnerExplain(String master) {
  if (master == 'external') {
    return 'The other system sends stock counts for linked dishes of linked branches. A count that reaches zero closes the dish for that branch, '
        'and a new count reopens it. A count you type by hand is replaced at the next update.';
  }
  return 'Stock is not synced. You can still count stock by hand on the stock screen, and dishes are closed or reopened by hand.';
}

String autoSoldOutExplain(bool on) => on
    ? 'A dish is closed for the branch when its count reaches zero, but only if it is available at that moment.'
    : 'A count of zero is shown on the stock screen, but the dish stays on sale.';

String autoRestockExplain(bool on) => on
    ? 'A dish that was closed because of a zero count is reopened when the count is above zero. A dish your staff closed by hand stays closed.'
    : 'Dishes closed because of a zero count stay closed until staff reopen them.';

/// One line for each thing that is sent, for the push switches.
class PushOption {
  const PushOption({required this.key, required this.title, required this.hint});

  final String key;
  final String title;
  final String hint;
}

const List<PushOption> pushOptions = [
  PushOption(
    key: 'orders',
    title: 'Send finished orders',
    hint: 'When an order is completed, with its items, totals, VAT, service charge and discounts.',
  ),
  PushOption(
    key: 'payments',
    title: 'Send payments and refunds',
    hint: 'When a payment succeeds or a refund is recorded.',
  ),
  PushOption(
    key: 'invoices',
    title: 'Send invoices',
    hint: 'An invoice number and the invoice data for each completed order, for tax and accounting.',
  ),
  PushOption(
    key: 'cancellations',
    title: 'Send cancelled orders',
    hint: 'When an order is cancelled or rejected, so the other system can undo the sale.',
  ),
];

// ---------------------------------------------------------------------------
// Validation (the same rules as the database)
// ---------------------------------------------------------------------------

final RegExp _urlPattern = RegExp(r'^https://[a-z0-9]([a-z0-9.-]*[a-z0-9])?(:[0-9]{1,5})?(/\S*)?$', caseSensitive: false);
final RegExp _ipv4Pattern = RegExp(r'^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$');
final RegExp _hostPattern = RegExp(r'^https://([^/:]+)', caseSensitive: false);

/// Null when the address is acceptable. An empty address is acceptable (it is optional until the
/// connection is switched on).
String? validateBaseUrl(String? text) {
  final url = (text ?? '').trim();
  if (url.isEmpty) return null;
  if (url.length > 400 || !_urlPattern.hasMatch(url)) {
    return 'The address must start with https:// and be a valid web address.';
  }
  final host = (_hostPattern.firstMatch(url)?.group(1) ?? '').toLowerCase();
  if (host == 'localhost' ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal') ||
      _ipv4Pattern.hasMatch(host) ||
      !host.contains('.')) {
    return 'Use a public web address with a domain name. Local and private addresses are not allowed.';
  }
  return null;
}

String? validateConnectionName(String? text) {
  final name = (text ?? '').trim();
  if (name.isEmpty) return 'Enter a name, for example Main branch POS.';
  if (name.length > 80) return 'Use up to 80 characters.';
  return null;
}

/// A key or secret: 8 to 300 characters without spaces.
String? validateSecret(String? text, {required String what}) {
  final value = (text ?? '').trim();
  if (value.isEmpty) return null;
  if (value.length < 8 || value.length > 300) return 'The $what must be 8 to 300 characters.';
  if (RegExp(r'\s').hasMatch(value)) return 'The $what must not contain spaces.';
  return null;
}

/// True when at least one of the two secrets is filled in and both are valid.
bool credentialsReady(String apiKey, String signingSecret) {
  final k = apiKey.trim();
  final s = signingSecret.trim();
  if (k.isEmpty && s.isEmpty) return false;
  return validateSecret(k, what: 'API key') == null && validateSecret(s, what: 'signing secret') == null;
}

String? validateExternalId(String? text, {String what = 'product id'}) {
  final value = (text ?? '').trim();
  if (value.isEmpty) return 'Enter the $what of the other system.';
  if (value.length > 120) return 'The $what is too long. Use up to 120 characters.';
  return null;
}

/// The reason a draft cannot be saved, or null.
String? draftProblem(IntegrationDraft d) {
  final name = validateConnectionName(d.name);
  if (name != null) return name;
  return validateBaseUrl(d.baseUrl);
}

// ---------------------------------------------------------------------------
// Inbound key
// ---------------------------------------------------------------------------

/// "ezk_... 1a2b", what is shown for a key that is stored. The key itself cannot be shown again.
String inboundKeyMask(String? hint) {
  if (hint == null || hint.isEmpty) return 'No key yet';
  return 'ezk_... $hint';
}

/// The address the other system calls, built from the project address.
String integrationInboundUrl(String supabaseUrl) {
  final base = supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
  if (base.isEmpty) return '';
  return '$base/functions/v1/integrations-inbound';
}

// ---------------------------------------------------------------------------
// Events and history
// ---------------------------------------------------------------------------

String eventKindLabel(String kind) {
  switch (kind) {
    case 'order_completed':
      return 'Order completed';
    case 'payment_recorded':
      return 'Payment recorded';
    case 'invoice_issued':
      return 'Invoice issued';
    case 'order_cancelled':
      return 'Order cancelled';
    case 'refund_issued':
      return 'Refund issued';
    case 'test':
      return 'Test event';
  }
  return kind;
}

String eventStatusLabel(String status) {
  switch (status) {
    case 'pending':
      return 'Waiting';
    case 'sending':
      return 'Sending';
    case 'sent':
      return 'Sent';
    case 'failed':
      return 'Failed';
    case 'skipped':
      return 'Skipped';
  }
  return status;
}

String eventStatusTone(String status) {
  switch (status) {
    case 'sent':
      return 'success';
    case 'failed':
      return 'danger';
    case 'skipped':
      return 'warning';
    case 'sending':
      return 'info';
  }
  return 'neutral';
}

/// The filters of the outbox: key (null for all) and label.
const List<(String?, String)> eventFilters = [
  (null, 'All'),
  ('failed', 'Failed'),
  ('skipped', 'Skipped'),
  ('pending', 'Waiting'),
  ('sent', 'Sent'),
];

/// "Order 1042" or "Payment of 1,250" or "Test event", for the title of an event row.
String eventTitle(IntegrationEvent e) {
  final label = eventKindLabel(e.kind);
  if (e.orderNo != null && e.orderNo!.isNotEmpty) return '$label, order ${e.orderNo}';
  return label;
}

/// The second line of an event row: branch, when, and what happened.
String eventSubtitle(IntegrationEvent e, DateTime now) {
  final parts = <String>[];
  if (e.branchName != null) parts.add(e.branchName!);
  parts.add(timeAgo(e.createdAt, now));
  if (e.status == 'sent' && e.sentAt != null) {
    parts.add('sent ${timeAgo(e.sentAt, now)}');
  } else if (e.status == 'pending' && e.attempts > 0 && e.nextAttemptAt != null) {
    parts.add('next try ${nextTryText(e.nextAttemptAt, now)}');
  } else if (e.attempts > 0) {
    parts.add(_plural(e.attempts, 'try', 'tries'));
  }
  return parts.join(', ');
}

/// "in 2 minutes", "in 3 hours", "now".
String nextTryText(DateTime? at, DateTime now) {
  if (at == null) return 'soon';
  final secs = at.difference(now).inSeconds;
  if (secs <= 5) return 'now';
  if (secs < 90) return 'in $secs seconds';
  final mins = (secs / 60).round();
  if (mins < 90) return 'in $mins minutes';
  final hours = (mins / 60).round();
  return hours == 1 ? 'in 1 hour' : 'in $hours hours';
}

/// The wait after the nth failed try, in seconds. The same schedule as the database.
int backoffSeconds(int attempts) {
  const steps = [30, 120, 600, 1800, 3600, 10800, 21600, 43200];
  final index = attempts < 1 ? 0 : (attempts > steps.length ? steps.length - 1 : attempts - 1);
  return steps[index];
}

/// The most tries an event gets before staff must retry it by hand.
const int maxEventTries = 8;

/// Why an event needs a person, in one sentence, or null for an event that needs nothing.
String? eventAdvice(IntegrationEvent e) {
  if (e.status == 'skipped' && e.lastError == 'Branch not mapped') {
    return 'This branch is not linked to a branch of the other system. Link it, then retry.';
  }
  if (e.status == 'skipped' && e.lastError == 'Skipped by staff') {
    return 'Skipped by staff. Retry it if the other system still needs it.';
  }
  if (e.status == 'failed') {
    return e.attempts >= maxEventTries
        ? 'Failed after $maxEventTries tries. Check the other system, then retry.'
        : 'The other system refused this event. Fix the cause, then retry.';
  }
  if (e.unmappedItems > 0 && e.status != 'sent') {
    return '${_plural(e.unmappedItems, 'dish is', 'dishes are')} not linked to a product and will be sent without a product id.';
  }
  return null;
}

String syncDirectionLabel(String direction) => direction == 'in' ? 'Received' : 'Sent';

String syncStatusLabel(String status) {
  switch (status) {
    case 'applied':
      return 'Applied';
    case 'partial':
      return 'Partly applied';
    case 'rejected':
      return 'Refused';
    case 'error':
      return 'Error';
  }
  return status;
}

String syncStatusTone(String status) {
  switch (status) {
    case 'applied':
      return 'success';
    case 'partial':
      return 'warning';
    case 'rejected':
    case 'error':
      return 'danger';
  }
  return 'neutral';
}

String syncKindLabel(String kind) {
  switch (kind) {
    case 'stock':
      return 'Stock counts';
    case 'prices':
      return 'Dish prices';
    case 'menu':
      return 'Menu pull';
    case 'status':
      return 'Connection status';
    case 'test':
      return 'Test event';
  }
  final known = eventKindLabel(kind);
  if (known != kind) return known;
  return kind.isEmpty ? 'Sync' : kind.replaceAll('_', ' ');
}

/// A short line that sums up a sync log entry from its summary.
String syncSummary(SyncLogEntry e) {
  final s = e.summary;
  int n(String key) {
    final v = s[key];
    if (v is num) return v.toInt();
    if (v is String) return int.tryParse(v) ?? 0;
    return 0;
  }

  final parts = <String>[];
  if (s.containsKey('applied')) parts.add('${n('applied')} applied');
  if (s.containsKey('unchanged') && n('unchanged') > 0) parts.add('${n('unchanged')} unchanged');
  if (s.containsKey('closed') && n('closed') > 0) parts.add('${n('closed')} closed');
  if (s.containsKey('reopened') && n('reopened') > 0) parts.add('${n('reopened')} reopened');
  if (s.containsKey('rejected') && n('rejected') > 0) parts.add('${n('rejected')} refused');
  if (parts.isEmpty) {
    final status = s['status'];
    if (status is String && status.isNotEmpty) return 'Status: ${statusLabel(status)}';
    final reason = s['reason'] ?? s['error'];
    if (reason is String && reason.isNotEmpty) return reason;
    return '';
  }
  return parts.join(', ');
}

// ---------------------------------------------------------------------------
// Dish mapping: CSV import and export
// ---------------------------------------------------------------------------

/// The columns of the mapping file.
const List<String> mappingColumns = ['sku', 'item_id', 'external_product_id', 'external_sku'];

/// One row of a mapping file, ready for `import_item_map`.
class MappingRow {
  const MappingRow({required this.line, this.itemId, this.sku, required this.externalProductId, this.externalSku});

  /// The line in the file, starting at 1 for the header.
  final int line;
  final String? itemId;
  final String? sku;
  final String externalProductId;
  final String? externalSku;

  Map<String, dynamic> toJson() => {
        if (itemId != null) 'item_id': itemId,
        if (sku != null) 'sku': sku,
        'external_product_id': externalProductId,
        if (externalSku != null) 'external_sku': externalSku,
      };
}

/// The result of reading a mapping file.
class MappingParse {
  const MappingParse({this.rows = const [], this.problems = const [], this.fatal, this.blank = 0});

  final List<MappingRow> rows;

  /// Lines with no product id. They are skipped without a complaint, so a file exported with every
  /// dish can be filled in a little at a time.
  final int blank;

  /// Lines that cannot be sent, each with its reason.
  final List<String> problems;

  /// The whole file cannot be used.
  final String? fatal;

  bool get usable => fatal == null && rows.isNotEmpty;
}

/// How many rows one import call carries.
const int mappingChunk = 500;

/// The most rows a file may hold.
const int mappingMaxRows = 5000;

const Map<String, String> _headerAliases = {
  'sku': 'sku',
  'dish_sku': 'sku',
  'ez_sku': 'sku',
  'item_id': 'item_id',
  'dish_id': 'item_id',
  'id': 'item_id',
  'external_product_id': 'external_product_id',
  'external_id': 'external_product_id',
  'product_id': 'external_product_id',
  'pos_product_id': 'external_product_id',
  'external_sku': 'external_sku',
  'product_sku': 'external_sku',
  'pos_sku': 'external_sku',
};

String _normalizeHeader(String raw) => raw.trim().toLowerCase().replaceAll(RegExp(r'[\s\-]+'), '_');

final RegExp _uuidPattern = RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$', caseSensitive: false);

bool looksLikeId(String text) => _uuidPattern.hasMatch(text.trim());

/// Reads the text of a mapping file. The first line names the columns. Each row needs the dish (by
/// `sku` or `item_id`) and the `external_product_id`.
MappingParse parseMappingCsv(String text) {
  final table = CsvCodec.parse(text);
  if (table.isEmpty) return const MappingParse(fatal: 'The file is empty.');
  final header = <String?>[for (final cell in table.first) _headerAliases[_normalizeHeader(cell)]];
  final hasDish = header.contains('sku') || header.contains('item_id');
  if (!hasDish || !header.contains('external_product_id')) {
    return const MappingParse(
      fatal: 'The first line must name the columns. Use sku (or item_id) and external_product_id, and optionally external_sku.',
    );
  }
  final rows = <MappingRow>[];
  final problems = <String>[];
  final seenProducts = <String, int>{};
  final seenDishes = <String, int>{};
  var blank = 0;
  for (var i = 1; i < table.length; i++) {
    final line = i + 1;
    final cells = table[i];
    String? cell(String key) {
      final at = header.indexOf(key);
      if (at < 0 || at >= cells.length) return null;
      final t = cells[at].trim();
      return t.isEmpty ? null : t;
    }

    if (cells.every((c) => c.trim().isEmpty)) continue;
    final sku = cell('sku');
    final itemId = cell('item_id');
    final external = cell('external_product_id');
    if (external == null) {
      blank++;
      continue;
    }
    if (sku == null && itemId == null) {
      problems.add('Line $line: give the dish sku or id.');
      continue;
    }
    if (external.length > 120) {
      problems.add('Line $line: external_product_id is too long.');
      continue;
    }
    if (itemId != null && !looksLikeId(itemId)) {
      problems.add('Line $line: item_id is not a valid id.');
      continue;
    }
    final dishKey = (itemId ?? sku!).toLowerCase();
    final earlierDish = seenDishes[dishKey];
    if (earlierDish != null) {
      problems.add('Line $line: this dish already appears on line $earlierDish.');
      continue;
    }
    final earlierProduct = seenProducts[external];
    if (earlierProduct != null) {
      problems.add('Line $line: the product $external already appears on line $earlierProduct.');
      continue;
    }
    seenDishes[dishKey] = line;
    seenProducts[external] = line;
    rows.add(MappingRow(line: line, itemId: itemId, sku: itemId == null ? sku : null, externalProductId: external, externalSku: cell('external_sku')));
  }
  if (rows.length > mappingMaxRows) {
    return MappingParse(fatal: 'The file has ${rows.length} rows. Import up to $mappingMaxRows at a time.', problems: problems, blank: blank);
  }
  if (rows.isEmpty && problems.isEmpty) {
    return MappingParse(
      fatal: blank == 0 ? 'The file has a header but no rows.' : 'No row has a product id yet. Fill in external_product_id, then import again.',
      blank: blank,
    );
  }
  return MappingParse(rows: rows, problems: problems, blank: blank);
}

/// Splits rows into the chunks sent one call at a time.
List<List<MappingRow>> chunkRows(List<MappingRow> rows, {int size = mappingChunk}) {
  final out = <List<MappingRow>>[];
  for (var i = 0; i < rows.length; i += size) {
    out.add(rows.sublist(i, i + size > rows.length ? rows.length : i + size));
  }
  return out;
}

/// The blank file a person fills in.
String buildMappingTemplate() => CsvCodec.encode(
      const [
        ['sku', 'external_product_id', 'external_sku'],
        ['LAT-01', 'POS-1001', 'POS-LATTE'],
      ],
      bom: true,
    );

/// The current mapping as a file, to edit and import again.
String buildMappingExport(List<ItemMapRow> rows) => CsvCodec.encode(
      [
        ['sku', 'item_id', 'dish', 'external_product_id', 'external_sku'],
        for (final r in rows) [r.sku ?? '', r.itemId, r.name, r.externalProductId ?? '', r.externalSku ?? ''],
      ],
      bom: true,
    );

const String mappingTemplateName = 'ez-menu-product-mapping-template';

String mappingExportName(String connectionName, DateTime now) {
  final safe = connectionName.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  final mm = now.month.toString().padLeft(2, '0');
  final dd = now.day.toString().padLeft(2, '0');
  return 'product-mapping-${safe.isEmpty ? 'connection' : safe}-${now.year}$mm$dd';
}

/// Merges the answers of several import calls into one report.
ImportReport mergeReports(List<ImportReport> reports, {List<int> offsets = const []}) {
  var total = 0;
  var created = 0;
  var updated = 0;
  var unchanged = 0;
  var unmatchedCount = 0;
  var conflictCount = 0;
  final unmatched = <ImportProblem>[];
  final conflicts = <ImportProblem>[];
  for (var i = 0; i < reports.length; i++) {
    final r = reports[i];
    final offset = i < offsets.length ? offsets[i] : 0;
    total += r.total;
    created += r.created;
    updated += r.updated;
    unchanged += r.unchanged;
    unmatchedCount += r.unmatchedCount;
    conflictCount += r.conflictCount;
    for (final p in r.unmatched) {
      unmatched.add(ImportProblem(row: p.row + offset, reason: p.reason));
    }
    for (final p in r.conflicts) {
      conflicts.add(ImportProblem(row: p.row + offset, reason: p.reason));
    }
  }
  return ImportReport(
    total: total,
    created: created,
    updated: updated,
    unchanged: unchanged,
    unmatchedCount: unmatchedCount,
    conflictCount: conflictCount,
    unmatched: unmatched,
    conflicts: conflicts,
  );
}

/// The sentences of the result of an import.
List<String> importSummaryLines(ImportReport r) {
  final out = <String>[];
  out.add('${_plural(r.matched, 'dish', 'dishes')} linked or confirmed out of ${_plural(r.total, 'row')}.');
  if (r.created > 0) out.add('${_plural(r.created, 'new link', 'new links')} added.');
  if (r.updated > 0) out.add('${_plural(r.updated, 'link')} changed.');
  if (r.unchanged > 0) out.add('${r.unchanged} already matched.');
  if (r.unmatchedCount > 0) {
    out.add('${_plural(r.unmatchedCount, 'row')} did not match a dish.');
  }
  if (r.conflictCount > 0) {
    out.add('${_plural(r.conflictCount, 'row')} would link a dish or a product twice and was left alone.');
  }
  return out;
}

/// The progress line while a long file is imported.
String importProgressText(int done, int total) => 'Imported $done of $total rows';

// ---------------------------------------------------------------------------
// Mapping list
// ---------------------------------------------------------------------------

const List<(String, String)> mapFilters = [
  ('all', 'All dishes'),
  ('unmapped', 'Not linked'),
  ('mapped', 'Linked'),
];

String mappingProgressText(int mapped, int total) {
  if (total == 0) return 'No dishes yet';
  final pct = (mapped * 100 / total).floor();
  return '$mapped of $total dishes linked ($pct percent)';
}

String itemMapSubtitle(ItemMapRow r) {
  final parts = <String>[];
  if (r.category != null) parts.add(r.category!);
  if (r.sku != null) parts.add('SKU ${r.sku}');
  if (r.mapped) {
    parts.add('Product ${r.externalProductId}');
    if (r.externalSku != null) parts.add('Their SKU ${r.externalSku}');
  } else {
    parts.add('Not linked');
  }
  return parts.join(', ');
}
