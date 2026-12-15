import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:ez_menu/features/printing/printer_transport.dart';
import 'package:ez_menu/features/printing/printer_transport_web.dart' as web;
import 'package:ez_menu/features/printing/printing_logic.dart';
import 'package:flutter_test/flutter_test.dart';

/// A printer that records what it receives.
class FakePrinter {
  FakePrinter._(this.server);

  final ServerSocket server;
  final List<int> received = <int>[];
  final List<Socket> sockets = <Socket>[];
  final Completer<void> firstJobDone = Completer<void>();
  int connections = 0;

  static Future<FakePrinter> start({bool read = true}) async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final printer = FakePrinter._(server);
    server.listen((socket) {
      printer.connections++;
      printer.sockets.add(socket);
      if (!read) return;
      socket.listen(
        printer.received.addAll,
        onDone: () {
          if (!printer.firstJobDone.isCompleted) printer.firstJobDone.complete();
          socket.destroy();
        },
        onError: (Object _) {},
      );
    });
    return printer;
  }

  int get port => server.port;

  Future<void> stop() async {
    for (final s in sockets) {
      s.destroy();
    }
    await server.close();
  }
}

Future<PrintTransportException> failure(Future<Object?> Function() action) async {
  try {
    await action();
  } on PrintTransportException catch (e) {
    return e;
  }
  throw StateError('Expected a PrintTransportException.');
}

void main() {
  group('sendToNetworkPrinter on the Dart VM', () {
    test('the platform can send', () {
      expect(canSendToNetworkPrinter, isTrue);
    });

    test('delivers every byte, in order', () async {
      final printer = await FakePrinter.start();
      final bytes = Uint8List.fromList(List<int>.generate(10000, (i) => i % 251));
      await sendToNetworkPrinter(host: '127.0.0.1', port: printer.port, bytes: bytes);
      await printer.firstJobDone.future.timeout(const Duration(seconds: 5));
      expect(printer.received.length, bytes.length);
      expect(printer.received, bytes.toList());
      expect(printer.connections, 1);
      await printer.stop();
    });

    test('a small ESC/POS job arrives intact', () async {
      final printer = await FakePrinter.start();
      final bytes = Uint8List.fromList([0x1B, 0x40, 0x48, 0x69, 0x0A, 0x1D, 0x56, 0x01]);
      await sendToNetworkPrinter(host: ' 127.0.0.1 ', port: printer.port, bytes: bytes);
      await printer.firstJobDone.future.timeout(const Duration(seconds: 5));
      expect(printer.received, bytes.toList());
      await printer.stop();
    });

    test('two jobs use two connections', () async {
      final printer = await FakePrinter.start();
      await sendToNetworkPrinter(host: '127.0.0.1', port: printer.port, bytes: Uint8List.fromList([1, 2]));
      await sendToNetworkPrinter(host: '127.0.0.1', port: printer.port, bytes: Uint8List.fromList([3]));
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(printer.connections, 2);
      expect(printer.received, [1, 2, 3]);
      await printer.stop();
    });

    test('a refused connection says so in plain words', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final error = await failure(() => sendToNetworkPrinter(
            host: '127.0.0.1',
            port: port,
            bytes: Uint8List.fromList([1]),
            connectTimeout: const Duration(seconds: 2),
          ));
      expect(error.message, contains('refused the connection'));
      expect(error.message, contains('127.0.0.1:$port'));
      expect(error.message, contains('9100'));
    });

    test('a printer that stops reading ends in a timeout message', () async {
      final printer = await FakePrinter.start(read: false);
      final big = Uint8List(64 * 1024 * 1024);
      final watch = Stopwatch()..start();
      final error = await failure(() => sendToNetworkPrinter(
            host: '127.0.0.1',
            port: printer.port,
            bytes: big,
            sendTimeout: const Duration(milliseconds: 300),
          ));
      expect(error.message, contains('did not answer'));
      expect(watch.elapsed.inSeconds, lessThan(10));
      await printer.stop();
    });

    test('an address nobody answers gives a clear error and does not hang', () async {
      final watch = Stopwatch()..start();
      final error = await failure(() => sendToNetworkPrinter(
            host: '10.255.255.1',
            port: 9100,
            bytes: Uint8List.fromList([1]),
            connectTimeout: const Duration(milliseconds: 400),
          ));
      expect(watch.elapsed.inSeconds, lessThan(10));
      expect(
        error.message.contains('did not answer') ||
            error.message.contains('cannot reach') ||
            error.message.contains('refused') ||
            error.message.startsWith('Could not send'),
        isTrue,
      );
    });

    test('an empty address or a bad port is refused before connecting', () async {
      final noHost = await failure(() => sendToNetworkPrinter(host: '  ', port: 9100, bytes: Uint8List(1)));
      expect(noHost.message, contains('Enter the address'));
      final badPort = await failure(() => sendToNetworkPrinter(host: '127.0.0.1', port: 0, bytes: Uint8List(1)));
      expect(badPort.message, contains('1 to 65535'));
      final high = await failure(() => sendToNetworkPrinter(host: '127.0.0.1', port: 70000, bytes: Uint8List(1)));
      expect(high.message, contains('1 to 65535'));
    });
  });

  group('checkNetworkPrinter', () {
    test('returns how long the connection took', () async {
      final printer = await FakePrinter.start();
      final took = await checkNetworkPrinter(host: '127.0.0.1', port: printer.port);
      expect(took.inSeconds, lessThan(3));
      await printer.stop();
    });

    test('refused and invalid targets', () async {
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = server.port;
      await server.close();
      final refused = await failure(() => checkNetworkPrinter(host: '127.0.0.1', port: port));
      expect(refused.message, contains('refused'));
      final empty = await failure(() => checkNetworkPrinter(host: '', port: 9100));
      expect(empty.message, contains('Enter the address'));
    });
  });

  group('the browser stand-in', () {
    test('cannot send or check and says why', () async {
      expect(web.canSendToNetworkPrinter, isFalse);
      final send = await failure(() => web.sendToNetworkPrinter(host: 'x', port: 9100, bytes: Uint8List(1)));
      expect(send.message, browserCannotSendMessage);
      final check = await failure(() => web.checkNetworkPrinter(host: 'x', port: 9100));
      expect(check.message, contains('web browser'));
    });
  });

  group('describeSocketFailure', () {
    test('known error numbers and texts', () {
      expect(describeSocketFailure(host: 'h', port: 1, errno: 111), contains('refused'));
      expect(describeSocketFailure(host: 'h', port: 1, errno: 110), contains('did not answer'));
      expect(describeSocketFailure(host: 'h', port: 1, timedOut: true), contains('did not answer'));
      expect(describeSocketFailure(host: 'h', port: 1, message: 'Failed host lookup'), contains('was not found'));
      expect(describeSocketFailure(host: 'h', port: 1, errno: 113), contains('same network'));
      expect(describeSocketFailure(host: 'h', port: 1, message: 'Broken pipe'), contains('closed the connection'));
      expect(describeSocketFailure(host: 'h', port: 1, message: 'odd'), 'Could not send to the printer at h:1. odd');
      expect(describeSocketFailure(host: 'h', port: 1), 'Could not send to the printer at h:1.');
    });
  });
}
