import 'package:ez_menu/features/printing/printing_logic.dart';
import 'package:ez_menu/features/printing/printing_models.dart';
import 'package:flutter_test/flutter_test.dart';

final DateTime now = DateTime(2026, 12, 10, 12, 0);

Map<String, dynamic> printerJson({Map<String, dynamic> extra = const {}}) => {
      'id': 'p1',
      'branch_id': 'b1',
      'name': 'Kitchen counter',
      'kind': 'kitchen',
      'connection': 'network',
      'host': '192.168.1.50',
      'port': 9100,
      'paper_width_mm': 80,
      'render_mode': 'image',
      'copies': 2,
      'cut_paper': true,
      'open_drawer': false,
      'station_id': 's1',
      'station_name_en': 'Grill',
      'auto_events': ['accepted', 'ready'],
      'is_active': true,
      'last_status': 'ok',
      'last_checked_at': now.subtract(const Duration(minutes: 3)).toIso8601String(),
      'waiting_jobs': 2,
      'failed_jobs': 1,
      ...extra,
    };

void main() {
  group('models', () {
    test('a printer parses with its station and counts', () {
      final p = Printer.tryParse(printerJson())!;
      expect(p.name, 'Kitchen counter');
      expect(p.port, 9100);
      expect(p.copies, 2);
      expect(p.stationName, 'Grill');
      expect(p.autoEvents, ['accepted', 'ready']);
      expect(p.waitingJobs, 2);
      expect(p.failedJobs, 1);
      expect(p.lastCheckedAt, isNotNull);
    });

    test('a printer without an id does not parse, defaults fill the rest', () {
      expect(Printer.tryParse({'name': 'x'}), isNull);
      expect(Printer.tryParse('nope'), isNull);
      final p = Printer.tryParse({'id': 'p9', 'branch_id': 'b'})!;
      expect(p.port, 9100);
      expect(p.paperWidthMm, 80);
      expect(p.renderMode, 'image');
      expect(p.cutPaper, isTrue);
      expect(p.lastStatus, 'unknown');
    });

    test('the printers view reads the list, the stations and the right to manage', () {
      final view = PrintersView.tryParse({
        'can_manage': true,
        'printers': [printerJson(), {'name': 'broken'}],
        'stations': [
          {'id': 's1', 'name_en': 'Grill'},
        ],
      })!;
      expect(view.printers.length, 1);
      expect(view.stations.single.name, 'Grill');
      expect(view.canManage, isTrue);
      expect(PrintersView.tryParse({'error': 'not_allowed'}), isNull);
    });

    test('a claimed job carries the printer and the payload', () {
      final claimed = ClaimedJob.parseAll({
        'jobs': [
          {
            'id': 'j1',
            'printer_id': 'p1',
            'kind': 'kitchen_ticket',
            'status': 'printing',
            'attempts': 1,
            'payload': {'order_no': '1001'},
            'printer': printerJson(),
          },
          {'id': 'j2', 'printer_id': 'p1'},
        ],
      });
      expect(claimed.length, 1);
      expect(claimed.first.id, 'j1');
      expect(claimed.first.payload['order_no'], '1001');
      expect(claimed.first.printer.host, '192.168.1.50');
      expect(ClaimedJob.parseAll('x'), isEmpty);
    });

    test('the queue view reads jobs and counts', () {
      final view = PrintJobsView.tryParse({
        'jobs': [
          {'id': 'j1', 'printer_id': 'p1', 'kind': 'receipt', 'status': 'done', 'order_no': '7'},
        ],
        'counts': {'pending': 2, 'failed': 1},
      })!;
      expect(view.jobs.single.orderNo, '7');
      expect(view.count('pending'), 2);
      expect(view.count('done'), 0);
    });
  });

  group('wording', () {
    test('kinds, connections, events and statuses', () {
      expect(printerKindLabel('bar'), 'Bar printer');
      expect(jobStatusLabel('pending'), 'Waiting');
      expect(jobStatusLabel('done'), 'Printed');
      expect(jobStatusTone('failed'), 'danger');
      expect(jobStatusTone('done'), 'success');
      expect(jobKindLabel('test'), 'Test page');
      expect(connectionSendsFromApp('network'), isTrue);
      expect(connectionSendsFromApp('usb'), isFalse);
      expect(printEventLabel('accepted').isNotEmpty, isTrue);
      expect(eventsForKind('receipt'), isNot(contains('accepted')));
    });

    test('no wording holds an emoji, an arrow or an exclamation mark', () {
      final all = <String>[
        for (final k in printerKinds) ...[printerKindLabel(k), printerKindHint(k)],
        for (final c in printerConnections) ...[connectionLabel(c), connectionShortLabel(c), connectionNote(c)],
        for (final e in printAutoEvents) ...[printEventLabel(e), printEventHint(e)],
        for (final s in printJobStatuses) jobStatusLabel(s),
        browserCannotSendMessage,
      ];
      for (final text in all) {
        expect(text.contains('!'), isFalse);
        expect(text.runes.every((r) => r < 0x2190 || r > 0x2BFF), isTrue);
        expect(text.runes.every((r) => r < 0x1F000), isTrue);
      }
    });

    test('agoText', () {
      expect(agoText(now.subtract(const Duration(seconds: 10)), now), 'just now');
      expect(agoText(now.subtract(const Duration(minutes: 1)), now), '1 minute ago');
      expect(agoText(now.subtract(const Duration(minutes: 12)), now), '12 minutes ago');
      expect(agoText(now.subtract(const Duration(hours: 1)), now), '1 hour ago');
      expect(agoText(now.subtract(const Duration(days: 1)), now), 'yesterday');
      expect(agoText(now.subtract(const Duration(days: 4)), now), '4 days ago');
    });

    test('job progress', () {
      expect(jobProgressText(const PrintJob(id: 'j', printerId: 'p', kind: 'receipt', status: 'cancelled'), now), 'Cancelled');
      expect(
        jobProgressText(const PrintJob(id: 'j', printerId: 'p', kind: 'receipt', status: 'pending'), now),
        'Waiting for a device to print it',
      );
      expect(
        jobProgressText(PrintJob(id: 'j', printerId: 'p', kind: 'receipt', status: 'done', printedAt: now.subtract(const Duration(minutes: 2))), now),
        'Printed 2 minutes ago',
      );
      expect(
        jobProgressText(const PrintJob(id: 'j', printerId: 'p', kind: 'receipt', status: 'failed', attempts: 3, lastError: 'Paper is out'), now),
        'Failed after 3 tries. Paper is out.',
      );
      expect(
        jobProgressText(PrintJob(id: 'j', printerId: 'p', kind: 'receipt', status: 'pending', attempts: 1, nextAttemptAt: now.add(const Duration(seconds: 30))), now),
        startsWith('Attempt 1 of 3 did not work, next try in'),
      );
    });

    test('printer lines', () {
      final p = Printer.tryParse(printerJson())!;
      expect(printerSummary(p), 'Kitchen printer, 192.168.1.50:9100, 80 mm, Station Grill');
      expect(printerCheckText(p, now), 'Answered 3 minutes ago');
      expect(printerCheckText(Printer.tryParse(printerJson(extra: {'last_status': 'unknown', 'last_checked_at': null}))!, now), isNull);
    });

    test('print errors are one short sentence', () {
      expect(describePrintError(const PrintTransportException('Paper out.')), 'Paper out.');
      expect(describePrintError(StateError('boom')), 'boom');
      expect(describePrintError(Exception('a\n  b')), 'a b');
      expect(describePrintError(Exception('')), 'The print failed for an unknown reason.');
      expect(describePrintError(Exception('x' * 400)).length, 280);
    });
  });

  group('checks that mirror the database', () {
    test('printer hosts', () {
      for (final good in ['192.168.1.50', 'kitchen-printer', 'printer.local', 'a', '10.0.0.1']) {
        expect(isValidPrinterHost(good), isTrue);
      }
      for (final bad in ['', 'http://x', '192.168.1', '999.1.1.1', 'a b', '-a', 'a_b', '1.2.3.4.5']) {
        expect(isValidPrinterHost(bad), isFalse);
      }
      expect(isValidPrinterHost(null), isFalse);
    });

    test('bluetooth addresses', () {
      expect(normalizeBluetoothAddress('001122aabbcc'), '00:11:22:AA:BB:CC');
      expect(normalizeBluetoothAddress('00-11-22-aa-bb-cc'), '00:11:22:AA:BB:CC');
      expect(isValidBluetoothAddress('00:11:22:AA:BB:CC'), isTrue);
      expect(isValidBluetoothAddress('00:11:22:aa:bb:cc'), isFalse);
      expect(isValidBluetoothAddress(null), isFalse);
    });
  });

  group('PrinterDraft', () {
    const good = PrinterDraft(name: 'Kitchen', host: '192.168.1.50');

    test('a complete network printer passes', () {
      expect(good.validate(), isEmpty);
    });

    test('needs a name and a clean address and port', () {
      expect(const PrinterDraft(host: '1.2.3.4').validate().keys, ['name']);
      expect(const PrinterDraft(name: 'k', host: '').validate().keys, ['host']);
      expect(const PrinterDraft(name: 'k', host: 'http://1.2.3.4').validate()['host'], contains('without http'));
      expect(const PrinterDraft(name: 'k', host: '1.2.3.4:9100').validate().keys, ['host']);
      expect(const PrinterDraft(name: 'k', host: '1.2.3.4', port: '0').validate().keys, ['port']);
      expect(const PrinterDraft(name: 'k', host: '1.2.3.4', port: 'abc').validate().keys, ['port']);
      expect(const PrinterDraft(name: 'k', host: '1.2.3.4', port: '65536').validate().keys, ['port']);
      expect(PrinterDraft(name: 'x' * 61, host: '1.2.3.4').validate().keys, ['name']);
    });

    test('bluetooth needs a valid address and no host', () {
      expect(const PrinterDraft(name: 'k', connection: 'bluetooth').validate().keys, ['bt_address']);
      expect(const PrinterDraft(name: 'k', connection: 'bluetooth', btAddress: '001122AABBCC').validate(), isEmpty);
    });

    test('copies from 1 to 5 and no station on a receipt printer', () {
      expect(const PrinterDraft(name: 'k', host: '1.2.3.4', copies: 6).validate().keys, ['copies']);
      expect(const PrinterDraft(name: 'k', host: '1.2.3.4', copies: 0).validate().keys, ['copies']);
      expect(const PrinterDraft(name: 'k', host: '1.2.3.4', kind: 'receipt', stationId: 's').validate().keys, ['station']);
    });

    test('rpc parameters use the SQL names and drop what does not apply', () {
      final params = const PrinterDraft(name: ' Kitchen ', host: ' 1.2.3.4 ', port: '9101', stationId: 's1', autoEvents: ['accepted']).rpcParams('b1');
      expect(params['p_branch_id'], 'b1');
      expect(params['p_name'], 'Kitchen');
      expect(params['p_host'], '1.2.3.4');
      expect(params['p_port'], 9101);
      expect(params['p_bt_address'], isNull);
      expect(params['p_station_id'], 's1');
      expect(params['p_auto_events'], ['accepted']);
      for (final key in ['p_id', 'p_kind', 'p_connection', 'p_paper_width_mm', 'p_render_mode', 'p_copies', 'p_cut_paper', 'p_open_drawer', 'p_is_active']) {
        expect(params.containsKey(key), isTrue);
      }
      final receipt = const PrinterDraft(name: 'r', kind: 'receipt', host: '1.2.3.4', stationId: 's1').rpcParams('b1');
      expect(receipt['p_station_id'], isNull);
      final bt = const PrinterDraft(name: 'b', connection: 'bluetooth', btAddress: '001122aabbcc').rpcParams('b1');
      expect(bt['p_host'], isNull);
      expect(bt['p_bt_address'], '00:11:22:AA:BB:CC');
    });

    test('from() round trips a printer', () {
      final p = Printer.tryParse(printerJson())!;
      final draft = PrinterDraft.from(p);
      expect(draft.id, 'p1');
      expect(draft.host, '192.168.1.50');
      expect(draft.port, '9100');
      expect(draft.copies, 2);
      expect(draft.validate(), isEmpty);
      expect(draft.isNew, isFalse);
    });
  });
}
