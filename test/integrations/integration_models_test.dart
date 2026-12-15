import 'package:ez_menu/features/integrations/integration_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('errors', () {
    test('the code is read from an error answer', () {
      expect(integrationErrorCode({'error': 'not_allowed'}), 'not_allowed');
      expect(integrationErrorCode({'ok': true}), isNull);
      expect(integrationErrorCode({'error': ''}), isNull);
      expect(integrationErrorCode('x'), isNull);
      expect(integrationErrorCode(null), isNull);
      expect(integrationErrorText('not_allowed'), contains('permission'));
      expect(integrationErrorText('weird'), 'Something went wrong. Try again.');
    });
  });

  group('IntegrationList', () {
    test('rows are read with their counts and health', () {
      final list = IntegrationList.tryParse({
        'connections': [
          {
            'id': 'c1',
            'provider': 'ez_pos',
            'name': 'POS',
            'base_url': 'https://pos.example.com',
            'status': 'connected',
            'health': 'attention',
            'master_stock': 'external',
            'master_menu_price': 'external',
            'push_invoices': true,
            'push_orders': false,
            'inbound_key_hint': 'abcd',
            'has_inbound_key': true,
            'consecutive_failures': 2,
            'last_success_at': '2026-12-10T10:00:00Z',
            'last_error': 'HTTP 500',
            'counts': {'pending': 1, 'failed': 2, 'skipped': 3, 'sent_24h': 4, 'sent': 5},
            'branches_mapped': 1,
            'items_mapped': 7,
            'has_credentials': true,
          },
          {'provider': 'webhook'},
          'junk',
        ],
      });
      expect(list, isNotNull);
      expect(list!.connections.length, 1);
      final c = list.connections.single;
      expect([c.id, c.provider, c.name, c.baseUrl, c.status, c.health], ['c1', 'ez_pos', 'POS', 'https://pos.example.com', 'connected', 'attention']);
      expect([c.externalStock, c.externalPrices, c.pushInvoices, c.pushOrders, c.pushPayments, c.pushCancellations], [true, true, true, false, true, true]);
      expect([c.inboundKeyHint, c.hasInboundKey, c.consecutiveFailures, c.lastError], ['abcd', true, 2, 'HTTP 500']);
      expect(c.lastSuccessAt, DateTime.utc(2026, 12, 10, 10));
      expect([c.counts.pending, c.counts.failed, c.counts.skipped, c.counts.sent24h, c.counts.sent], [1, 2, 3, 4, 5]);
      expect(c.counts.needAttention, 5);
      expect([c.branchesMapped, c.itemsMapped, c.hasCredentials, c.isLive], [1, 7, true, true]);
    });

    test('defaults are the safe ones', () {
      final c = Integration.tryParse({'id': 'c', 'provider': 'ez_erp'})!;
      expect([c.status, c.masterMenuPrice, c.masterStock, c.health], ['draft', 'ez_menu', 'none', 'draft']);
      expect([c.pushOrders, c.pushPayments, c.pushInvoices, c.pushCancellations], [true, true, false, true]);
      expect([c.stockAutoSoldOut, c.stockAutoRestock], [true, true]);
      expect(c.isLive, isFalse);
      expect(c.counts.needAttention, 0);
    });

    test('an error answer is not a list', () {
      expect(IntegrationList.tryParse({'error': 'not_allowed'}), isNull);
      expect(IntegrationList.tryParse(null), isNull);
      expect(IntegrationList.tryParse({'connections': []})!.connections, isEmpty);
      expect(Integration.tryParse({}), isNull);
    });
  });

  group('IntegrationDetail', () {
    test('branches, counts and the last sync', () {
      final d = IntegrationDetail.tryParse({
        'connection': {'id': 'c1', 'provider': 'ez_pos', 'name': 'POS', 'status': 'paused'},
        'counts': {'pending': 2, 'failed': 1},
        'health': 'paused',
        'has_api_key': true,
        'has_signing_secret': false,
        'branches': [
          {'branch_id': 'b1', 'name_en': 'Main', 'is_active': true, 'external_branch_id': 'BR-1'},
          {'branch_id': 'b2', 'name_en': null, 'name_bn': 'শাখা', 'is_active': false, 'external_branch_id': null},
        ],
        'items_total': 10,
        'items_mapped': 4,
        'last_sync': {'direction': 'in', 'kind': 'stock', 'status': 'partial', 'at': '2026-12-10T10:00:00Z'},
      });
      expect(d, isNotNull);
      expect(d!.connection.health, 'paused');
      expect([d.connection.counts.pending, d.connection.counts.failed], [2, 1]);
      expect([d.hasApiKey, d.hasSigningSecret], [true, false]);
      expect(d.branches.length, 2);
      expect([d.branches[0].name, d.branches[0].mapped, d.branches[0].externalBranchId], ['Main', true, 'BR-1']);
      expect([d.branches[1].name, d.branches[1].mapped, d.branches[1].isActive], ['শাখা', false, false]);
      expect([d.branchesMapped, d.itemsTotal, d.itemsMapped, d.itemsUnmapped], [1, 10, 4, 6]);
      expect([d.lastSync!.direction, d.lastSync!.kind, d.lastSync!.status], ['in', 'stock', 'partial']);
    });

    test('a missing last sync stays empty and unmapped never goes below zero', () {
      final d = IntegrationDetail.tryParse({
        'connection': {'id': 'c1', 'provider': 'webhook'},
        'items_total': 2,
        'items_mapped': 5,
      })!;
      expect(d.lastSync, isNull);
      expect(d.itemsUnmapped, 0);
      expect(d.branches, isEmpty);
    });

    test('secrets are never part of the model', () {
      final d = IntegrationDetail.tryParse({
        'connection': {'id': 'c1', 'provider': 'webhook', 'api_key': 'SECRET', 'signing_secret': 'SECRET'},
        'has_api_key': true,
      })!;
      expect(d.toString().contains('SECRET'), isFalse);
      expect(d.hasApiKey, isTrue);
    });

    test('an error or an empty answer is not a detail', () {
      expect(IntegrationDetail.tryParse({'error': 'not_allowed'}), isNull);
      expect(IntegrationDetail.tryParse({}), isNull);
      expect(IntegrationDetail.tryParse(null), isNull);
    });
  });

  group('ItemMapPage', () {
    test('dishes with and without a link', () {
      final page = ItemMapPage.tryParse({
        'total': 2,
        'mapped': 1,
        'unmapped': 1,
        'items': [
          {
            'item_id': 'i1',
            'name_en': 'Latte',
            'sku': 'LAT',
            'price': '200.50',
            'category_en': 'Cups',
            'external_product_id': 'P1',
            'external_sku': 'S1',
            'last_synced_at': '2026-12-10T10:00:00Z',
          },
          {'item_id': 'i2', 'name_bn': 'চা', 'price': 30},
          {'name_en': 'No id'},
        ],
      })!;
      expect([page.total, page.mapped, page.unmapped, page.items.length], [2, 1, 1, 2]);
      expect([page.items[0].name, page.items[0].price, page.items[0].mapped, page.items[0].externalSku], ['Latte', 200.5, true, 'S1']);
      expect([page.items[1].name, page.items[1].mapped, page.items[1].sku], ['চা', false, null]);
      expect(ItemMapPage.tryParse({'error': 'not_allowed'}), isNull);
    });
  });

  group('EventPage', () {
    test('events carry the numbers the outbox shows', () {
      final page = EventPage.tryParse({
        'total': 3,
        'counts': {'pending': 1, 'failed': 1, 'skipped': 0, 'sent_24h': 9, 'sent': 20},
        'events': [
          {
            'id': 'e1',
            'kind': 'order_completed',
            'status': 'failed',
            'attempts': 8,
            'last_error': 'HTTP 500',
            'created_at': '2026-12-10T10:00:00Z',
            'branch_name': 'Main',
            'order_no': '1042',
            'total': '1250.00',
            'unmapped_items': '2',
          },
          {'id': 'e2', 'kind': 'payment_recorded', 'amount': '500'},
          {'kind': 'test'},
        ],
      })!;
      expect([page.total, page.events.length, page.counts.sent24h, page.counts.sent], [3, 2, 9, 20]);
      final e = page.events.first;
      expect([e.id, e.kind, e.status, e.attempts, e.lastError, e.branchName, e.orderNo, e.total, e.unmappedItems], ['e1', 'order_completed', 'failed', 8, 'HTTP 500', 'Main', '1042', '1250.00', 2]);
      expect(page.events[1].status, 'pending');
      expect(page.events[1].amount, '500');
      expect(EventPage.tryParse({'error': 'not_allowed'}), isNull);
    });
  });

  group('SyncLogPage', () {
    test('entries keep their summary', () {
      final page = SyncLogPage.tryParse({
        'total': 5,
        'entries': [
          {'id': 'l1', 'direction': 'in', 'kind': 'stock', 'status': 'partial', 'summary': {'applied': 2, 'rejected': 1}, 'created_at': '2026-12-10T10:00:00Z'},
          {'id': 'l2', 'kind': 'status'},
          {'kind': 'x'},
        ],
      })!;
      expect([page.total, page.entries.length], [5, 2]);
      expect(page.entries.first.summary['applied'], 2);
      expect([page.entries[1].direction, page.entries[1].status, page.entries[1].summary], ['out', 'applied', <String, dynamic>{}]);
      expect(SyncLogPage.tryParse({'error': 'not_allowed'}), isNull);
    });
  });

  group('ImportReport', () {
    test('counts and the rows that were not applied', () {
      final r = ImportReport.tryParse({
        'ok': true,
        'total': 12,
        'created': 5,
        'updated': 1,
        'unchanged': 2,
        'unmatched_count': 3,
        'conflict_count': 1,
        'matched': 8,
        'unmatched': [
          {'row': 4, 'reason': 'No dish has the SKU X'},
          {'row': 5},
        ],
        'conflicts': [
          {'row': 9, 'reason': 'already linked'},
        ],
      })!;
      expect([r.total, r.created, r.updated, r.unchanged, r.matched, r.problems], [12, 5, 1, 2, 8, 4]);
      expect([r.unmatched[0].row, r.unmatched[0].reason], [4, 'No dish has the SKU X']);
      expect(r.unmatched[1].reason, 'Not applied');
      expect(r.conflicts.single.row, 9);
      expect(ImportReport.tryParse({'error': 'not_allowed'}), isNull);
    });
  });

  group('IntegrationDraft', () {
    test('the parameters of save_integration carry every setting', () {
      const draft = IntegrationDraft(provider: 'ez_pos', name: '  Main POS  ', baseUrl: '  ');
      expect(draft.rpcParams('biz1'), {
        'p_business_id': 'biz1',
        'p_connection_id': null,
        'p_provider': 'ez_pos',
        'p_name': 'Main POS',
        'p_base_url': null,
        'p_master_menu_price': 'ez_menu',
        'p_master_stock': 'none',
        'p_push_orders': true,
        'p_push_payments': true,
        'p_push_invoices': false,
        'p_push_cancellations': true,
        'p_stock_auto_sold_out': true,
        'p_stock_auto_restock': true,
      });
    });

    test('a draft made from a connection keeps its id and settings', () {
      final c = Integration.tryParse({
        'id': 'c1',
        'provider': 'ez_erp',
        'name': 'ERP',
        'base_url': 'https://erp.example.com',
        'master_stock': 'external',
        'push_invoices': true,
        'stock_auto_restock': false,
      })!;
      final d = IntegrationDraft.from(c);
      final p = d.rpcParams('b');
      expect([p['p_connection_id'], p['p_provider'], p['p_base_url'], p['p_master_stock'], p['p_push_invoices'], p['p_stock_auto_restock']], ['c1', 'ez_erp', 'https://erp.example.com', 'external', true, false]);
    });

    test('copyWith changes one thing and can clear the address', () {
      const d = IntegrationDraft(provider: 'webhook', name: 'Hook', baseUrl: 'https://x.example.com');
      final changed = d.copyWith(pushInvoices: true, masterStock: 'external');
      expect([changed.pushInvoices, changed.masterStock, changed.name, changed.baseUrl], [true, 'external', 'Hook', 'https://x.example.com']);
      expect(d.copyWith(clearBaseUrl: true).baseUrl, isNull);
      expect(d.copyWith(name: 'Other').name, 'Other');
      expect(d.copyWith().id, isNull);
    });
  });
}
