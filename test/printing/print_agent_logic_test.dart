import 'dart:async';
import 'dart:typed_data';

import 'package:ez_menu/features/printing/print_agent_logic.dart';
import 'package:ez_menu/features/printing/printing_logic.dart';
import 'package:ez_menu/features/printing/printing_models.dart';
import 'package:flutter_test/flutter_test.dart';

ClaimedJob job(String id, {String printerId = 'p1', String connection = 'network'}) => ClaimedJob(
      job: PrintJob(id: id, printerId: printerId, kind: 'kitchen_ticket', status: 'printing', attempts: 1),
      printer: Printer(
        id: printerId,
        branchId: 'b1',
        name: 'Printer $printerId',
        kind: 'kitchen',
        connection: connection,
        host: '192.168.1.5',
      ),
    );

/// Everything the agent needs, as fakes that record what happened.
class Harness {
  Harness({PrintAgentConfig config = const PrintAgentConfig()}) {
    core = PrintAgentCore(
      claim: (branch, limit, connections) async {
        claimCalls.add((branch, limit, connections));
        if (claimError != null) throw claimError!;
        if (batches.isEmpty) return <ClaimedJob>[];
        return batches.removeAt(0);
      },
      render: (j) async {
        rendered.add(j.id);
        final hook = renderHook;
        if (hook != null) await hook(j);
        return Uint8List.fromList([1, 2, 3]);
      },
      send: (printer, bytes) async {
        sent.add(sendTag(printer.id, bytes));
        final hook = sendHook;
        if (hook != null) await hook(printer);
      },
      report: (id, ok, error) async {
        if (reportFailures > 0) {
          reportFailures--;
          reportAttempts.add(id);
          throw StateError('offline');
        }
        reports.add((id, ok, error));
      },
      config: config,
      onStatus: statuses.add,
    );
  }

  late final PrintAgentCore core;
  final List<List<ClaimedJob>> batches = [];
  final List<(String, int, List<String>)> claimCalls = [];
  final List<String> rendered = [];
  final List<String> sent = [];
  final List<(String, bool, String?)> reports = [];
  final List<String> reportAttempts = [];
  final List<PrintAgentStatus> statuses = [];
  Object? claimError;
  int reportFailures = 0;
  Future<void> Function(Printer printer)? sendHook;
  Future<void> Function(ClaimedJob job)? renderHook;

  String currentJob = '';
  String sendTag(String printerId, Uint8List bytes) => '$printerId:${bytes.length}';

  List<String> get reportedIds => reports.map((r) => r.$1).toList();
}

Future<void> until(bool Function() condition, {int ms = 3000}) async {
  final end = DateTime.now().add(Duration(milliseconds: ms));
  while (!condition()) {
    if (DateTime.now().isAfter(end)) throw StateError('Timed out waiting for the condition.');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  group('agentBackoff', () {
    test('doubles with every failure and stops at the maximum', () {
      expect(agentBackoff(0), const Duration(seconds: 5));
      expect(agentBackoff(1), const Duration(seconds: 10));
      expect(agentBackoff(2), const Duration(seconds: 20));
      expect(agentBackoff(3), const Duration(seconds: 40));
      expect(agentBackoff(4), const Duration(seconds: 60));
      expect(agentBackoff(50), const Duration(seconds: 60));
    });

    test('follows the base and the maximum it is given', () {
      expect(agentBackoff(1, base: const Duration(seconds: 1), max: const Duration(seconds: 3)), const Duration(seconds: 2));
      expect(agentBackoff(3, base: const Duration(seconds: 1), max: const Duration(seconds: 3)), const Duration(seconds: 3));
    });
  });

  group('one poll', () {
    test('asks for the branch, the limit and the connections it can send to', () async {
      final h = Harness(config: const PrintAgentConfig(claimLimit: 4));
      h.core.selectBranch('b1');
      await h.core.runCycle();
      expect(h.claimCalls.length, 1);
      expect(h.claimCalls.first.$1, 'b1');
      expect(h.claimCalls.first.$2, 4);
      expect(h.claimCalls.first.$3, ['network']);
    });

    test('does nothing without a branch', () async {
      final h = Harness();
      final cycle = await h.core.runCycle();
      expect(cycle.claimed, 0);
      expect(h.claimCalls, isEmpty);
    });

    test('prints and reports every job', () async {
      final h = Harness();
      h.batches.add([job('j1'), job('j2', printerId: 'p2')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(cycle.claimed, 2);
      expect(cycle.printed, 2);
      expect(h.sent.length, 2);
      expect(h.reports.toSet(), {('j1', true, null), ('j2', true, null)});
      expect(cycle.resultFor('j1')!.outcome, AgentJobOutcome.printed);
      expect(cycle.nextDelay, const Duration(seconds: 5));
      expect(h.core.status.printed, 2);
      expect(h.core.status.lastPrintedAt, isNotNull);
    });

    test('a full batch is followed by a quick second poll', () async {
      final h = Harness(config: const PrintAgentConfig(claimLimit: 2));
      h.batches.add([job('j1'), job('j2')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(cycle.nextDelay, const Duration(milliseconds: 500));
    });

    test('results come back in the order the server listed the jobs', () async {
      final h = Harness();
      h.batches.add([job('a', printerId: 'p1'), job('b', printerId: 'p2'), job('c', printerId: 'p1')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(cycle.results.map((r) => r.jobId).toList(), ['a', 'b', 'c']);
    });
  });

  group('failures', () {
    test('one job failing does not stop the others', () async {
      final h = Harness();
      h.sendHook = (printer) async {
        if (h.sent.length == 2) throw const PrintTransportException('Paper is out.');
      };
      h.batches.add([job('j1'), job('j2'), job('j3')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(cycle.resultFor('j1')!.outcome, AgentJobOutcome.printed);
      expect(cycle.resultFor('j2')!.outcome, AgentJobOutcome.failed);
      expect(cycle.resultFor('j2')!.error, 'Paper is out.');
      expect(cycle.resultFor('j3')!.outcome, AgentJobOutcome.printed);
      expect(h.reports, [('j1', true, null), ('j2', false, 'Paper is out.'), ('j3', true, null)]);
      expect(h.core.status.failed, 1);
    });

    test('a printer that fails does not hold back another printer', () async {
      final h = Harness();
      h.sendHook = (printer) async {
        if (printer.id == 'p1') throw const PrintTransportException('Printer one is off.');
      };
      h.batches.add([job('j1', printerId: 'p1'), job('j2', printerId: 'p2')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(cycle.failed, 1);
      expect(cycle.printed, 1);
    });

    test('a drawing error is reported and nothing is sent', () async {
      final h = Harness();
      h.renderHook = (j) async => throw StateError('Bad payload');
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(h.sent, isEmpty);
      expect(cycle.resultFor('j1')!.outcome, AgentJobOutcome.failed);
      expect(h.reports.single, ('j1', false, 'Bad payload'));
    });

    test('a job that draws to nothing fails with a clear message', () async {
      final core = PrintAgentCore(
        claim: (b, l, c) async => [job('j1')],
        render: (j) async => Uint8List(0),
        send: (p, b) async => fail('Nothing should be sent'),
        report: (id, ok, error) async {},
      )..selectBranch('b1');
      final cycle = await core.runCycle();
      expect(cycle.resultFor('j1')!.error, 'There was nothing to print for this job.');
    });

    test('a printer this app cannot send to is reported without drawing', () async {
      final h = Harness();
      h.batches.add([job('j1', connection: 'bluetooth')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(h.rendered, isEmpty);
      expect(h.sent, isEmpty);
      expect(cycle.resultFor('j1')!.outcome, AgentJobOutcome.failed);
      expect(cycle.resultFor('j1')!.error, contains('cannot send to'));
    });

    test('a slow printer is cut off after the job timeout', () async {
      final h = Harness(config: const PrintAgentConfig(jobTimeout: Duration(milliseconds: 60)));
      h.sendHook = (printer) => Completer<void>().future;
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(cycle.resultFor('j1')!.outcome, AgentJobOutcome.failed);
      expect(cycle.resultFor('j1')!.error, contains('took too long'));
      expect(h.core.jobsInFlight, isEmpty);
    });

    test('drawing that never ends is cut off too', () async {
      final h = Harness(config: const PrintAgentConfig(jobTimeout: Duration(milliseconds: 60)));
      h.renderHook = (j) => Completer<void>().future;
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(cycle.resultFor('j1')!.error, 'Drawing the ticket took too long.');
      expect(h.sent, isEmpty);
    });
  });

  group('polling the server', () {
    test('a failed poll backs off and the next good poll resets it', () async {
      final h = Harness();
      h.core.selectBranch('b1');
      h.claimError = StateError('No internet');
      final first = await h.core.runCycle();
      expect(first.claimError, 'No internet');
      expect(first.nextDelay, const Duration(seconds: 10));
      expect(h.core.status.offline, isTrue);
      final second = await h.core.runCycle();
      expect(second.nextDelay, const Duration(seconds: 20));
      expect(h.core.status.consecutiveFailures, 2);
      h.claimError = null;
      final third = await h.core.runCycle();
      expect(third.claimError, isNull);
      expect(third.nextDelay, const Duration(seconds: 5));
      expect(h.core.status.offline, isFalse);
      expect(h.core.status.lastError, isNull);
    });

    test('the status text says what is going on', () {
      final now = DateTime(2026, 12, 10, 12);
      expect(printAgentStatusText(const PrintAgentStatus(), now), 'This device is not printing for this branch.');
      expect(
        printAgentStatusText(const PrintAgentStatus(running: true, consecutiveFailures: 2, lastError: 'No internet.'), now),
        'Cannot reach the server, trying again shortly. No internet.',
      );
      expect(printAgentStatusText(const PrintAgentStatus(running: true, working: 1), now), 'Printing one job now.');
      expect(printAgentStatusText(const PrintAgentStatus(running: true, working: 3), now), 'Printing 3 jobs now.');
      expect(
        printAgentStatusText(PrintAgentStatus(running: true, lastPrintedAt: now.subtract(const Duration(minutes: 5))), now),
        'Ready. Checking for new jobs every few seconds. Last print 5 minutes ago.',
      );
    });
  });

  group('order and overlap', () {
    test('jobs of one printer go one after the other, printers work side by side', () async {
      final h = Harness();
      final release = Completer<void>();
      final started = <String>[];
      h.sendHook = (printer) async {
        started.add(printer.id);
        if (printer.id == 'p1' && started.where((s) => s == 'p1').length == 1) await release.future;
      };
      h.batches.add([job('j1', printerId: 'p1'), job('j2', printerId: 'p1'), job('j3', printerId: 'p2')]);
      h.core.selectBranch('b1');
      final cycle = h.core.runCycle();
      await until(() => started.contains('p2'));
      expect(started, ['p1', 'p2']);
      expect(h.core.jobsInFlight.contains('j1'), isTrue);
      expect(h.core.jobsInFlight.contains('j2'), isFalse);
      release.complete();
      await cycle;
      expect(started, ['p1', 'p2', 'p1']);
      expect(h.reportedIds.toSet(), {'j1', 'j2', 'j3'});
    });

    test('a job id is sent once even when the server lists it twice', () async {
      final h = Harness();
      h.batches.add([job('j1'), job('j1'), job('j2')]);
      h.core.selectBranch('b1');
      final cycle = await h.core.runCycle();
      expect(h.sent.length, 2);
      expect(cycle.results.map((r) => r.jobId).toList(), ['j1', 'j2']);
      expect(h.reportedIds.toList()..sort(), ['j1', 'j2']);
    });

    test('a second poll while one is running joins it instead of claiming again', () async {
      final h = Harness();
      final release = Completer<void>();
      h.sendHook = (printer) => release.future;
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      final first = h.core.runCycle();
      await until(() => h.core.jobsInFlight.contains('j1'));
      final second = h.core.runCycle();
      expect(identical(first, second), isTrue);
      release.complete();
      await first;
      expect(h.claimCalls.length, 1);
      expect(h.sent.length, 1);
      expect(h.core.jobsInFlight, isEmpty);
    });

    test('a new poll after the first one has finished claims again', () async {
      final h = Harness();
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      await h.core.runCycle();
      h.batches.add([job('j2')]);
      await h.core.runCycle();
      expect(h.claimCalls.length, 2);
      expect(h.sent.length, 2);
    });
  });

  group('branch changes and stopping', () {
    test('when the branch changes the rest of the batch is left alone', () async {
      final h = Harness();
      final release = Completer<void>();
      h.sendHook = (printer) => h.sent.length == 1 ? release.future : Future<void>.value();
      h.batches.add([job('j1'), job('j2'), job('j3', printerId: 'p2')]);
      h.core.selectBranch('b1');
      final cycle = h.core.runCycle();
      await until(() => h.core.jobsInFlight.contains('j1'));
      h.core.selectBranch('b2');
      release.complete();
      final result = await cycle;
      expect(result.resultFor('j1')!.outcome, AgentJobOutcome.printed);
      expect(result.resultFor('j2')!.outcome, AgentJobOutcome.abandoned);
      expect(h.sent.length, 2);
      expect(h.reportedIds, contains('j1'));
      expect(h.reportedIds, isNot(contains('j2')));
    });

    test('stop leaves the jobs that have not begun and reports the one in progress', () async {
      final h = Harness();
      final release = Completer<void>();
      h.sendHook = (printer) => h.sent.length == 1 ? release.future : Future<void>.value();
      h.batches.add([job('j1'), job('j2')]);
      h.core.selectBranch('b1');
      final cycle = h.core.runCycle();
      await until(() => h.core.jobsInFlight.contains('j1'));
      h.core.stop();
      expect(h.core.branchId, isNull);
      release.complete();
      final result = await cycle;
      expect(result.resultFor('j1')!.outcome, AgentJobOutcome.printed);
      expect(result.resultFor('j2')!.outcome, AgentJobOutcome.abandoned);
      expect(h.reports.length, 1);
    });

    test('jobs claimed just as the branch changes are not printed at all', () async {
      final h = Harness();
      final claimRelease = Completer<void>();
      final core = PrintAgentCore(
        claim: (b, l, c) async {
          await claimRelease.future;
          return [job('j1')];
        },
        render: (j) async {
          h.rendered.add(j.id);
          return Uint8List.fromList([1]);
        },
        send: (p, b) async => h.sent.add('x'),
        report: (id, ok, error) async => h.reports.add((id, ok, error)),
      )..selectBranch('b1');
      final cycle = core.runCycle();
      core.selectBranch('b2');
      claimRelease.complete();
      final result = await cycle;
      expect(result.resultFor('j1')!.outcome, AgentJobOutcome.abandoned);
      expect(h.sent, isEmpty);
      expect(h.reports, isEmpty);
    });
  });

  group('results the server did not get', () {
    test('a report that fails is offered again at the next poll', () async {
      final h = Harness();
      h.reportFailures = 1;
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      await h.core.runCycle();
      expect(h.core.status.unreported, 1);
      expect(h.reports, isEmpty);
      await h.core.runCycle();
      expect(h.core.status.unreported, 0);
      expect(h.reports, [('j1', true, null)]);
    });

    test('a job that was printed is not printed again when the server hands it out again', () async {
      final h = Harness();
      h.reportFailures = 2;
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      await h.core.runCycle();
      expect(h.sent.length, 1);
      h.batches.add([job('j1')]);
      final second = await h.core.runCycle();
      expect(h.sent.length, 1);
      expect(second.resultFor('j1')!.outcome, AgentJobOutcome.skipped);
      expect(h.reports, [('j1', true, null)]);
      expect(h.core.status.unreported, 0);
    });

    test('a failed job that the server hands out again is tried again', () async {
      final h = Harness();
      var fail = true;
      h.sendHook = (printer) async {
        if (fail) throw const PrintTransportException('Cover open.');
      };
      h.reportFailures = 1;
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      await h.core.runCycle();
      fail = false;
      h.batches.add([job('j1')]);
      final second = await h.core.runCycle();
      expect(second.resultFor('j1')!.outcome, AgentJobOutcome.printed);
      expect(h.sent.length, 2);
    });

    test('a result the server keeps refusing is dropped after a few tries', () async {
      final h = Harness(config: const PrintAgentConfig(maxReportTries: 3));
      h.reportFailures = 100;
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      await h.core.runCycle();
      expect(h.core.status.unreported, 1);
      await h.core.runCycle();
      await h.core.runCycle();
      expect(h.core.status.unreported, 0);
      expect(h.reportAttempts.length, 3);
    });
  });

  group('the loop', () {
    test('polls on its own, prints, and stops when told to', () async {
      final h = Harness(
        config: const PrintAgentConfig(pollInterval: Duration(milliseconds: 15), drainDelay: Duration(milliseconds: 5)),
      );
      h.batches.add([job('j1')]);
      h.core.start('b1');
      expect(h.core.isRunning, isTrue);
      await until(() => h.reports.isNotEmpty);
      await until(() => h.claimCalls.length >= 3);
      h.core.stop();
      expect(h.core.isRunning, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 60));
      final calls = h.claimCalls.length;
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(h.claimCalls.length, calls);
      expect(h.reports.single, ('j1', true, null));
    });

    test('moving to another branch polls the new branch', () async {
      final h = Harness(config: const PrintAgentConfig(pollInterval: Duration(milliseconds: 10)));
      h.core.start('b1');
      await until(() => h.claimCalls.isNotEmpty);
      h.core.start('b2');
      await until(() => h.claimCalls.any((c) => c.$1 == 'b2'));
      final last = h.claimCalls.length;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(h.claimCalls.skip(last - 1).every((c) => c.$1 == 'b2'), isTrue);
      h.core.stop();
    });

    test('a server that cannot be reached slows the polling down', () async {
      final h = Harness(
        config: const PrintAgentConfig(pollInterval: Duration(milliseconds: 5), maxBackoff: Duration(milliseconds: 300)),
      );
      h.claimError = StateError('offline');
      h.core.start('b1');
      await Future<void>.delayed(const Duration(milliseconds: 250));
      h.core.stop();
      expect(h.claimCalls.length, lessThan(8));
      expect(h.claimCalls.length, greaterThan(1));
    });

    test('starting twice does not run two loops and an empty branch stops it', () async {
      final h = Harness(config: const PrintAgentConfig(pollInterval: Duration(milliseconds: 20)));
      h.core.start('b1');
      h.core.start('b1');
      await Future<void>.delayed(const Duration(milliseconds: 90));
      h.core.start('');
      expect(h.core.isRunning, isFalse);
      expect(h.claimCalls.length, lessThan(8));
    });

    test('the status callback reports the changes', () async {
      final h = Harness();
      h.batches.add([job('j1')]);
      h.core.selectBranch('b1');
      await h.core.runCycle();
      expect(h.statuses, isNotEmpty);
      expect(h.statuses.any((s) => s.working == 1), isTrue);
      expect(h.statuses.last.working, 0);
    });
  });
}
