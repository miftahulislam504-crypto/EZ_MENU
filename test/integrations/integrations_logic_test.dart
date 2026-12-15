import 'package:ez_menu/features/integrations/integration_models.dart';
import 'package:ez_menu/features/integrations/integrations_logic.dart';
import 'package:flutter_test/flutter_test.dart';

const String uuid = '123e4567-e89b-12d3-a456-426614174000';

Integration conn({
  String health = 'healthy',
  String status = 'connected',
  EventCounts counts = const EventCounts(),
  int failures = 0,
  DateTime? lastSuccess,
  String? baseUrl = 'https://pos.example.com/hooks',
  bool externalPrices = false,
  bool hasInboundKey = false,
}) =>
    Integration(
      id: 'c1',
      provider: 'ez_pos',
      name: 'Main POS',
      baseUrl: baseUrl,
      status: status,
      health: health,
      counts: counts,
      consecutiveFailures: failures,
      lastSuccessAt: lastSuccess,
      masterMenuPrice: externalPrices ? 'external' : 'ez_menu',
      hasInboundKey: hasInboundKey,
    );

IntegrationEvent event({
  String kind = 'order_completed',
  String status = 'pending',
  int attempts = 0,
  String? error,
  String? orderNo,
  String? branch,
  DateTime? created,
  DateTime? sent,
  DateTime? next,
  int unmapped = 0,
}) =>
    IntegrationEvent(
      id: 'e1',
      kind: kind,
      status: status,
      attempts: attempts,
      lastError: error,
      orderNo: orderNo,
      branchName: branch,
      createdAt: created,
      sentAt: sent,
      nextAttemptAt: next,
      unmappedItems: unmapped,
    );

void main() {
  final now = DateTime(2026, 12, 10, 12, 0);

  group('systems', () {
    test('three kinds, each with a label and a hint', () {
      expect([for (final p in providerKinds) p.key], ['ez_pos', 'ez_erp', 'webhook']);
      expect(providerLabel('ez_pos'), 'EZ POS');
      expect(providerLabel('ez_erp'), 'EZ ERP');
      expect(providerLabel('webhook'), 'Custom webhook');
      expect(providerLabel('x'), 'Other system');
      expect(providerHint('webhook'), isNotEmpty);
      expect(providerHint('x'), '');
    });
  });

  group('status and health', () {
    test('labels and tones', () {
      expect(healthLabel('healthy'), 'Working');
      expect(healthLabel('attention'), 'Needs attention');
      expect(healthLabel('error'), 'Error');
      expect(healthLabel('paused'), 'Paused');
      expect(healthLabel('draft'), 'Not switched on');
      expect(healthTone('healthy'), 'success');
      expect(healthTone('attention'), 'warning');
      expect(healthTone('error'), 'danger');
      expect(healthTone('paused'), 'neutral');
      expect(statusLabel('connected'), 'On');
      expect(statusLabel('error'), 'Stopped by errors');
    });

    test('timeAgo', () {
      expect(timeAgo(null, now), 'never');
      expect(timeAgo(now.subtract(const Duration(seconds: 30)), now), 'just now');
      expect(timeAgo(now.add(const Duration(minutes: 3)), now), 'just now');
      expect(timeAgo(now.subtract(const Duration(minutes: 1)), now), '1 minute ago');
      expect(timeAgo(now.subtract(const Duration(minutes: 5)), now), '5 minutes ago');
      expect(timeAgo(now.subtract(const Duration(minutes: 61)), now), '1 hour ago');
      expect(timeAgo(now.subtract(const Duration(hours: 3)), now), '3 hours ago');
      expect(timeAgo(now.subtract(const Duration(days: 1, hours: 2)), now), '1 day ago');
      expect(timeAgo(now.subtract(const Duration(days: 2)), now), '2 days ago');
      expect(timeAgo(DateTime(2026, 12, 2, 10, 0), now), '2 Dec 2026, 10:00');
    });

    test('healthSentence tells what to do', () {
      expect(healthSentence(conn(health: 'draft', status: 'draft'), now), 'Finish the setup, then switch it on. Nothing is sent yet.');
      expect(
        healthSentence(conn(health: 'paused', status: 'paused', counts: const EventCounts(pending: 3)), now),
        'Paused. 3 events are waiting and will be sent when you switch it back on.',
      );
      expect(
        healthSentence(conn(health: 'paused', status: 'paused', counts: const EventCounts(pending: 1)), now),
        'Paused. 1 event is waiting and will be sent when you switch it back on.',
      );
      expect(healthSentence(conn(health: 'paused', status: 'paused'), now), 'Paused. Nothing is sent until you switch it back on.');
      expect(
        healthSentence(conn(health: 'error', status: 'error', failures: 5), now),
        'Stopped after 5 failed tries in a row. Fix the cause, then retry the failed events.',
      );
      expect(
        healthSentence(conn(health: 'attention', counts: const EventCounts(failed: 2, skipped: 1)), now),
        '2 failed and 1 skipped. Open the connection to see why.',
      );
      expect(
        healthSentence(conn(health: 'attention', failures: 2), now),
        '2 failed tries in a row. Open the connection to see why.',
      );
      expect(healthSentence(conn(), now), 'On. Nothing sent yet.');
      expect(healthSentence(conn(counts: const EventCounts(pending: 2)), now), '2 events are waiting to be sent.');
      expect(healthSentence(conn(lastSuccess: now.subtract(const Duration(minutes: 5))), now), 'Last sent 5 minutes ago.');
    });
  });

  group('connect checklist', () {
    IntegrationDetail detail(Integration c, {bool key = false, bool secret = false, List<BranchMapRow> branches = const []}) =>
        IntegrationDetail(connection: c, hasApiKey: key, hasSigningSecret: secret, branches: branches);

    test('a new connection lists what is missing, in order', () {
      final lines = connectChecklist(detail(conn(baseUrl: null, health: 'draft', status: 'draft')));
      expect(lines, [
        'Add the web address of the other system, or switch off everything that is sent.',
        'Link at least one branch. Orders of a branch that is not linked are held back.',
      ]);
    });

    test('an address needs credentials', () {
      final lines = connectChecklist(detail(conn(status: 'draft', health: 'draft')));
      expect(lines.first, 'Save an API key or a signing secret.');
      expect(connectChecklist(detail(conn(status: 'draft', health: 'draft'), key: true)).contains('Save an API key or a signing secret.'), isFalse);
      expect(connectChecklist(detail(conn(status: 'draft', health: 'draft'), secret: true)).contains('Save an API key or a signing secret.'), isFalse);
    });

    test('prices owned by the other system need an inbound key', () {
      final lines = connectChecklist(detail(conn(status: 'draft', health: 'draft', externalPrices: true), key: true));
      expect(lines, contains('Create an inbound key, because the other system sends prices or stock.'));
      final ready = connectChecklist(detail(conn(status: 'draft', health: 'draft', externalPrices: true, hasInboundKey: true), key: true));
      expect(ready.contains('Create an inbound key, because the other system sends prices or stock.'), isFalse);
    });

    test('a connection that is ready has an empty list', () {
      final branches = [const BranchMapRow(branchId: 'b1', name: 'Main', externalBranchId: 'BR-1')];
      expect(connectChecklist(detail(conn(status: 'draft', health: 'draft'), key: true, branches: branches)), isEmpty);
    });

    test('only the branch line is a warning', () {
      expect(checklistBlocks('Add the web address of the other system, or switch off everything that is sent.'), isTrue);
      expect(checklistBlocks('Save an API key or a signing secret.'), isTrue);
      expect(checklistBlocks('Create an inbound key, because the other system sends prices or stock.'), isTrue);
      expect(checklistBlocks('Link at least one branch. Orders of a branch that is not linked are held back.'), isFalse);
    });
  });

  group('who owns what', () {
    test('every choice is explained in plain words', () {
      expect(priceOwnerLabel('external'), 'The other system');
      expect(priceOwnerLabel('ez_menu'), 'EZ Menu');
      expect(priceOwnerExplain('ez_menu'), contains('refused'));
      expect(priceOwnerExplain('external'), contains('keeps a log'));
      expect(stockOwnerLabel('external'), 'The other system');
      expect(stockOwnerLabel('none'), 'Nobody');
      expect(stockOwnerExplain('external'), contains('replaced at the next update'));
      expect(stockOwnerExplain('none'), contains('by hand'));
      expect(autoSoldOutExplain(true), contains('available at that moment'));
      expect(autoSoldOutExplain(false), contains('stays on sale'));
      expect(autoRestockExplain(true), contains('stays closed'));
      expect(autoRestockExplain(false), contains('until staff reopen'));
    });

    test('four things can be sent', () {
      expect([for (final o in pushOptions) o.key], ['orders', 'payments', 'invoices', 'cancellations']);
      for (final o in pushOptions) {
        expect(o.title, isNotEmpty);
        expect(o.hint.endsWith('.'), isTrue);
      }
    });
  });

  group('validation', () {
    test('a web address', () {
      expect(validateBaseUrl(null), isNull);
      expect(validateBaseUrl('   '), isNull);
      expect(validateBaseUrl('https://pos.example.com/hooks'), isNull);
      expect(validateBaseUrl('https://pos.example.com:8443/in?x=1'), isNull);
      expect(validateBaseUrl('  https://pos.example.com  '), isNull);
      const generic = 'The address must start with https:// and be a valid web address.';
      expect(validateBaseUrl('http://pos.example.com'), generic);
      expect(validateBaseUrl('pos.example.com'), generic);
      expect(validateBaseUrl('https://a b.com'), generic);
      expect(validateBaseUrl('https://${'a' * 400}.com'), generic);
      const private = 'Use a public web address with a domain name. Local and private addresses are not allowed.';
      expect(validateBaseUrl('https://localhost/x'), private);
      expect(validateBaseUrl('https://shop.localhost/x'), private);
      expect(validateBaseUrl('https://printer.local/x'), private);
      expect(validateBaseUrl('https://svc.internal/x'), private);
      expect(validateBaseUrl('https://127.0.0.1/x'), private);
      expect(validateBaseUrl('https://10.1.2.3:8080/x'), private);
      expect(validateBaseUrl('https://intranet/x'), private);
    });

    test('a name', () {
      expect(validateConnectionName(null), 'Enter a name, for example Main branch POS.');
      expect(validateConnectionName('  '), 'Enter a name, for example Main branch POS.');
      expect(validateConnectionName('Main POS'), isNull);
      expect(validateConnectionName('a' * 80), isNull);
      expect(validateConnectionName('a' * 81), 'Use up to 80 characters.');
    });

    test('a key or secret', () {
      expect(validateSecret(null, what: 'API key'), isNull);
      expect(validateSecret('', what: 'API key'), isNull);
      expect(validateSecret('short', what: 'API key'), 'The API key must be 8 to 300 characters.');
      expect(validateSecret('a' * 301, what: 'signing secret'), 'The signing secret must be 8 to 300 characters.');
      expect(validateSecret('abcd efgh', what: 'API key'), 'The API key must not contain spaces.');
      expect(validateSecret('abcdefgh', what: 'API key'), isNull);
      expect(validateSecret('a' * 300, what: 'API key'), isNull);
    });

    test('credentials are ready when one is filled and both are valid', () {
      expect(credentialsReady('', ''), isFalse);
      expect(credentialsReady('  ', ' '), isFalse);
      expect(credentialsReady('abcdefgh', ''), isTrue);
      expect(credentialsReady('', 'abcdefgh'), isTrue);
      expect(credentialsReady('abcdefgh', 'abcdefgh'), isTrue);
      expect(credentialsReady('abc', ''), isFalse);
      expect(credentialsReady('abcdefgh', 'x'), isFalse);
    });

    test('an id of the other system', () {
      expect(validateExternalId(null), 'Enter the product id of the other system.');
      expect(validateExternalId(' '), 'Enter the product id of the other system.');
      expect(validateExternalId('P-1'), isNull);
      expect(validateExternalId('a' * 121), 'The product id is too long. Use up to 120 characters.');
      expect(validateExternalId('', what: 'branch id'), 'Enter the branch id of the other system.');
    });

    test('a draft', () {
      expect(draftProblem(const IntegrationDraft(provider: 'ez_pos', name: '')), isNotNull);
      expect(draftProblem(const IntegrationDraft(provider: 'ez_pos', name: 'POS', baseUrl: 'http://x.com')), isNotNull);
      expect(draftProblem(const IntegrationDraft(provider: 'ez_pos', name: 'POS', baseUrl: 'https://x.example.com')), isNull);
      expect(draftProblem(const IntegrationDraft(provider: 'ez_pos', name: 'POS')), isNull);
    });
  });

  group('inbound key', () {
    test('the mask never shows more than the last four characters', () {
      expect(inboundKeyMask(null), 'No key yet');
      expect(inboundKeyMask(''), 'No key yet');
      expect(inboundKeyMask('ab12'), 'ezk_... ab12');
    });

    test('the address of the receiving function', () {
      expect(integrationInboundUrl('https://abc.supabase.co'), 'https://abc.supabase.co/functions/v1/integrations-inbound');
      expect(integrationInboundUrl('https://abc.supabase.co//'), 'https://abc.supabase.co/functions/v1/integrations-inbound');
      expect(integrationInboundUrl(''), '');
    });
  });

  group('events', () {
    test('labels', () {
      expect(eventKindLabel('order_completed'), 'Order completed');
      expect(eventKindLabel('payment_recorded'), 'Payment recorded');
      expect(eventKindLabel('invoice_issued'), 'Invoice issued');
      expect(eventKindLabel('order_cancelled'), 'Order cancelled');
      expect(eventKindLabel('refund_issued'), 'Refund issued');
      expect(eventKindLabel('test'), 'Test event');
      expect(eventKindLabel('other'), 'other');
      expect(eventStatusLabel('pending'), 'Waiting');
      expect(eventStatusLabel('sending'), 'Sending');
      expect(eventStatusLabel('sent'), 'Sent');
      expect(eventStatusLabel('failed'), 'Failed');
      expect(eventStatusLabel('skipped'), 'Skipped');
      expect(eventStatusTone('sent'), 'success');
      expect(eventStatusTone('failed'), 'danger');
      expect(eventStatusTone('skipped'), 'warning');
      expect(eventStatusTone('sending'), 'info');
      expect(eventStatusTone('pending'), 'neutral');
    });

    test('the filters start with all and cover every status a person acts on', () {
      expect(eventFilters.first, (null, 'All'));
      expect([for (final f in eventFilters) f.$1], [null, 'failed', 'skipped', 'pending', 'sent']);
    });

    test('titles', () {
      expect(eventTitle(event(orderNo: '1042')), 'Order completed, order 1042');
      expect(eventTitle(event(kind: 'test')), 'Test event');
      expect(eventTitle(event(kind: 'refund_issued', orderNo: '7')), 'Refund issued, order 7');
    });

    test('subtitles', () {
      expect(
        eventSubtitle(event(status: 'sent', branch: 'Main', created: now.subtract(const Duration(minutes: 5)), sent: now.subtract(const Duration(minutes: 2))), now),
        'Main, 5 minutes ago, sent 2 minutes ago',
      );
      expect(
        eventSubtitle(event(attempts: 2, created: now.subtract(const Duration(hours: 1)), next: now.add(const Duration(seconds: 120))), now),
        '1 hour ago, next try in 2 minutes',
      );
      expect(eventSubtitle(event(status: 'failed', attempts: 3, created: now.subtract(const Duration(minutes: 10))), now), '10 minutes ago, 3 tries');
      expect(eventSubtitle(event(status: 'failed', attempts: 1, created: now.subtract(const Duration(minutes: 10))), now), '10 minutes ago, 1 try');
      expect(eventSubtitle(event(status: 'failed', created: now.subtract(const Duration(minutes: 10))), now), '10 minutes ago');
    });

    test('nextTryText', () {
      expect(nextTryText(null, now), 'soon');
      expect(nextTryText(now.subtract(const Duration(minutes: 1)), now), 'now');
      expect(nextTryText(now.add(const Duration(seconds: 45)), now), 'in 45 seconds');
      expect(nextTryText(now.add(const Duration(seconds: 120)), now), 'in 2 minutes');
      expect(nextTryText(now.add(const Duration(hours: 1)), now), 'in 60 minutes');
      expect(nextTryText(now.add(const Duration(hours: 2)), now), 'in 2 hours');
    });

    test('the backoff matches the database', () {
      expect([for (var i = 1; i <= 8; i++) backoffSeconds(i)], [30, 120, 600, 1800, 3600, 10800, 21600, 43200]);
      expect(backoffSeconds(0), 30);
      expect(backoffSeconds(-3), 30);
      expect(backoffSeconds(9), 43200);
      expect(maxEventTries, 8);
    });

    test('advice', () {
      expect(eventAdvice(event(status: 'skipped', error: 'Branch not mapped')), 'This branch is not linked to a branch of the other system. Link it, then retry.');
      expect(eventAdvice(event(status: 'skipped', error: 'Skipped by staff')), 'Skipped by staff. Retry it if the other system still needs it.');
      expect(eventAdvice(event(status: 'failed', attempts: 8)), 'Failed after 8 tries. Check the other system, then retry.');
      expect(eventAdvice(event(status: 'failed', attempts: 2)), 'The other system refused this event. Fix the cause, then retry.');
      expect(eventAdvice(event(status: 'pending', unmapped: 2)), '2 dishes are not linked to a product and will be sent without a product id.');
      expect(eventAdvice(event(status: 'pending', unmapped: 1)), '1 dish is not linked to a product and will be sent without a product id.');
      expect(eventAdvice(event(status: 'sent', unmapped: 2)), isNull);
      expect(eventAdvice(event(status: 'pending')), isNull);
    });

    test('retry and skip depend on the status', () {
      expect(event(status: 'failed').canRetry, isTrue);
      expect(event(status: 'skipped').canRetry, isTrue);
      expect(event(status: 'pending').canRetry, isFalse);
      expect(event(status: 'sent').canRetry, isFalse);
      expect(event(status: 'pending').canSkip, isTrue);
      expect(event(status: 'failed').canSkip, isTrue);
      expect(event(status: 'skipped').canSkip, isFalse);
      expect(event(status: 'sent').canSkip, isFalse);
    });
  });

  group('sync history', () {
    SyncLogEntry entry(Map<String, dynamic> summary, {String kind = 'stock', String status = 'applied', String direction = 'in'}) =>
        SyncLogEntry(id: 'l1', direction: direction, kind: kind, status: status, summary: summary);

    test('labels', () {
      expect(syncDirectionLabel('in'), 'Received');
      expect(syncDirectionLabel('out'), 'Sent');
      expect(syncStatusLabel('applied'), 'Applied');
      expect(syncStatusLabel('partial'), 'Partly applied');
      expect(syncStatusLabel('rejected'), 'Refused');
      expect(syncStatusLabel('error'), 'Error');
      expect(syncStatusTone('applied'), 'success');
      expect(syncStatusTone('partial'), 'warning');
      expect(syncStatusTone('rejected'), 'danger');
      expect(syncStatusTone('error'), 'danger');
      expect(syncKindLabel('stock'), 'Stock counts');
      expect(syncKindLabel('prices'), 'Dish prices');
      expect(syncKindLabel('menu'), 'Menu pull');
      expect(syncKindLabel('status'), 'Connection status');
      expect(syncKindLabel('order_completed'), 'Order completed');
      expect(syncKindLabel('something_else'), 'something else');
      expect(syncKindLabel(''), 'Sync');
    });

    test('summaries', () {
      expect(syncSummary(entry({'applied': 3, 'unchanged': 1, 'closed': 2, 'rejected': 1})), '3 applied, 1 unchanged, 2 closed, 1 refused');
      expect(syncSummary(entry({'applied': 0, 'rejected': 2})), '0 applied, 2 refused');
      expect(syncSummary(entry({'applied': '4', 'reopened': 1})), '4 applied, 1 reopened');
      expect(syncSummary(entry({'status': 'paused'})), 'Status: Paused');
      expect(syncSummary(entry({'reason': 'The key was wrong'})), 'The key was wrong');
      expect(syncSummary(entry({'error': 'price_master_is_ez_menu'})), 'price_master_is_ez_menu');
      expect(syncSummary(entry({})), '');
    });
  });

  group('mapping file', () {
    test('rows are read with their line numbers', () {
      const csv = 'sku,external_product_id,external_sku\nLAT,P1,S1\nMOC,P2,\n';
      final parse = parseMappingCsv(csv);
      expect(parse.fatal, isNull);
      expect(parse.usable, isTrue);
      expect(parse.rows.length, 2);
      expect([parse.rows[0].line, parse.rows[0].sku, parse.rows[0].externalProductId, parse.rows[0].externalSku], [2, 'LAT', 'P1', 'S1']);
      expect([parse.rows[1].line, parse.rows[1].sku, parse.rows[1].externalSku], [3, 'MOC', null]);
      expect(parse.problems, isEmpty);
      expect(parse.blank, 0);
    });

    test('broken lines are reported and good ones kept', () {
      const csv = 'sku,external_product_id,external_sku\n'
          'LAT,P1,S1\n'
          ',P3,\n'
          'CAP,,\n'
          'LAT,P9,\n'
          'EXP,P1,\n';
      final parse = parseMappingCsv(csv);
      expect(parse.rows.length, 1);
      expect(parse.blank, 1);
      expect(parse.problems, [
        'Line 3: give the dish sku or id.',
        'Line 5: this dish already appears on line 2.',
        'Line 6: the product P1 already appears on line 2.',
      ]);
    });

    test('headers are matched in any case and with common names', () {
      final parse = parseMappingCsv('SKU,External Product ID,Product-SKU\nLAT,P1,S1\n');
      expect(parse.rows.single.externalProductId, 'P1');
      expect(parse.rows.single.externalSku, 'S1');
      final byId = parseMappingCsv('Dish-ID,pos_product_id\n$uuid,P1\n');
      expect(byId.rows.single.itemId, uuid);
    });

    test('a dish id must look like an id', () {
      final parse = parseMappingCsv('item_id,external_product_id\nnot-an-id,P1\n');
      expect(parse.rows, isEmpty);
      expect(parse.problems, ['Line 2: item_id is not a valid id.']);
      expect(parse.usable, isFalse);
    });

    test('an id wins over a sku on the same line', () {
      final parse = parseMappingCsv('sku,item_id,external_product_id\nLAT,$uuid,P1\n');
      expect(parse.rows.single.toJson(), {'item_id': uuid, 'external_product_id': 'P1'});
    });

    test('rows turn into the json of the database function', () {
      final parse = parseMappingCsv('sku,external_product_id,external_sku\nLAT,P1,S1\nMOC,P2,\n');
      expect(parse.rows[0].toJson(), {'sku': 'LAT', 'external_product_id': 'P1', 'external_sku': 'S1'});
      expect(parse.rows[1].toJson(), {'sku': 'MOC', 'external_product_id': 'P2'});
    });

    test('files that cannot be used', () {
      expect(parseMappingCsv('').fatal, 'The file is empty.');
      expect(parseMappingCsv('name,price\nA,1\n').fatal, startsWith('The first line must name the columns.'));
      expect(parseMappingCsv('sku\nLAT\n').fatal, startsWith('The first line must name the columns.'));
      expect(parseMappingCsv('sku,external_product_id\n').fatal, 'The file has a header but no rows.');
      expect(parseMappingCsv('sku,external_product_id\nLAT,\n').fatal, startsWith('No row has a product id yet.'));
      expect(parseMappingCsv('sku,external_product_id\nLAT,\n').blank, 1);
    });

    test('a long product id is a problem', () {
      final parse = parseMappingCsv('sku,external_product_id\nLAT,${'x' * 121}\n');
      expect(parse.problems, ['Line 2: external_product_id is too long.']);
    });

    test('too many rows', () {
      final b = StringBuffer('sku,external_product_id\n');
      for (var i = 0; i < mappingMaxRows + 1; i++) {
        b.write('S$i,P$i\n');
      }
      final parse = parseMappingCsv(b.toString());
      expect(parse.fatal, 'The file has 5001 rows. Import up to 5000 at a time.');
      expect(parse.usable, isFalse);
    });

    test('semicolons, quotes and a byte order mark are understood', () {
      final parse = parseMappingCsv('﻿sku;external_product_id\n"LAT";"P;1"\n');
      expect(parse.rows.single.externalProductId, 'P;1');
    });

    test('the template reads back as one row', () {
      final template = buildMappingTemplate();
      expect(template.startsWith('﻿sku,external_product_id,external_sku'), isTrue);
      final parse = parseMappingCsv(template);
      expect(parse.rows.single.sku, 'LAT-01');
      expect(parse.rows.single.externalProductId, 'POS-1001');
    });

    test('an export reads back, and dishes without a product are skipped quietly', () {
      final text = buildMappingExport(const [
        ItemMapRow(itemId: uuid, name: 'Latte', sku: 'LAT', externalProductId: 'P1', externalSku: 'S1'),
        ItemMapRow(itemId: '223e4567-e89b-12d3-a456-426614174000', name: 'Mocha'),
      ]);
      final parse = parseMappingCsv(text);
      expect(parse.rows.length, 1);
      expect(parse.rows.single.itemId, uuid);
      expect(parse.blank, 1);
      expect(parse.problems, isEmpty);
    });

    test('chunks', () {
      final rows = [for (var i = 0; i < 1201; i++) MappingRow(line: i + 2, sku: 'S$i', externalProductId: 'P$i')];
      final chunks = chunkRows(rows);
      expect([for (final c in chunks) c.length], [500, 500, 201]);
      expect(chunkRows(const []), isEmpty);
      expect(chunkRows(rows.take(3).toList(), size: 2).map((c) => c.length).toList(), [2, 1]);
    });

    test('file names', () {
      expect(mappingExportName('Cafe POS #1', DateTime(2026, 12, 9)), 'product-mapping-cafe-pos-1-20261209');
      expect(mappingExportName('', DateTime(2026, 1, 2)), 'product-mapping-connection-20260102');
    });
  });

  group('import result', () {
    test('reports from several calls are merged, with row numbers moved to the file', () {
      const a = ImportReport(total: 2, created: 1, unmatchedCount: 1, unmatched: [ImportProblem(row: 2, reason: 'No dish has the SKU X')]);
      const b = ImportReport(total: 2, updated: 1, conflictCount: 1, conflicts: [ImportProblem(row: 1, reason: 'already linked')]);
      final merged = mergeReports([a, b], offsets: [0, 500]);
      expect([merged.total, merged.created, merged.updated, merged.unmatchedCount, merged.conflictCount], [4, 1, 1, 1, 1]);
      expect(merged.unmatched.single.row, 2);
      expect(merged.conflicts.single.row, 501);
      expect(merged.matched, 2);
      expect(merged.problems, 2);
    });

    test('the summary reads like a sentence', () {
      const r = ImportReport(total: 10, created: 5, updated: 1, unchanged: 2, unmatchedCount: 1, conflictCount: 1);
      expect(importSummaryLines(r), [
        '8 dishes linked or confirmed out of 10 rows.',
        '5 new links added.',
        '1 link changed.',
        '2 already matched.',
        '1 row did not match a dish.',
        '1 row would link a dish or a product twice and was left alone.',
      ]);
      expect(importSummaryLines(const ImportReport(total: 1, created: 1)), ['1 dish linked or confirmed out of 1 row.', '1 new link added.']);
      expect(importProgressText(500, 1200), 'Imported 500 of 1200 rows');
    });
  });

  group('mapping list', () {
    test('progress', () {
      expect(mappingProgressText(3, 10), '3 of 10 dishes linked (30 percent)');
      expect(mappingProgressText(1, 3), '1 of 3 dishes linked (33 percent)');
      expect(mappingProgressText(0, 0), 'No dishes yet');
    });

    test('row subtitles', () {
      expect(
        itemMapSubtitle(const ItemMapRow(itemId: 'i', name: 'Latte', category: 'Cups', sku: 'LAT', externalProductId: 'P1', externalSku: 'S1')),
        'Cups, SKU LAT, Product P1, Their SKU S1',
      );
      expect(itemMapSubtitle(const ItemMapRow(itemId: 'i', name: 'Latte')), 'Not linked');
      expect(itemMapSubtitle(const ItemMapRow(itemId: 'i', name: 'Latte', sku: 'LAT')), 'SKU LAT, Not linked');
    });

    test('filters', () {
      expect([for (final f in mapFilters) f.$1], ['all', 'unmapped', 'mapped']);
    });
  });
}
