import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'printing_logic.dart';

/// True on Android, iOS and desktop, where the app can open a TCP connection
/// to a printer.
bool get canSendToNetworkPrinter => true;

/// Bytes per write, so a large picture does not fill the printer buffer in one go.
const int _chunkSize = 4096;

void _checkTarget(String host, int port) {
  if (host.trim().isEmpty) {
    throw const PrintTransportException('Enter the address of the printer first.');
  }
  if (port < 1 || port > 65535) {
    throw const PrintTransportException('The port must be a number from 1 to 65535.');
  }
}

PrintTransportException _failure(String host, int port, Object error) {
  if (error is PrintTransportException) return error;
  if (error is TimeoutException) {
    return PrintTransportException(describeSocketFailure(host: host, port: port, timedOut: true));
  }
  if (error is SocketException) {
    return PrintTransportException(describeSocketFailure(
      host: host,
      port: port,
      errno: error.osError?.errorCode,
      message: error.osError?.message ?? error.message,
    ));
  }
  return PrintTransportException(describeSocketFailure(host: host, port: port, message: error.toString()));
}

/// Opens a connection to the printer at [host]:[port], writes [bytes], waits
/// until they are handed over and closes. Throws a [PrintTransportException]
/// with a sentence the person can act on when anything goes wrong.
Future<void> sendToNetworkPrinter({
  required String host,
  required int port,
  required Uint8List bytes,
  Duration connectTimeout = const Duration(seconds: 5),
  Duration sendTimeout = const Duration(seconds: 20),
}) async {
  final target = host.trim();
  _checkTarget(target, port);
  Socket? socket;
  try {
    socket = await Socket.connect(target, port, timeout: connectTimeout);
    socket.setOption(SocketOption.tcpNoDelay, true);
    // Printers answer with status bytes; read and drop them so they cannot pile up.
    socket.listen((_) {}, onError: (Object _) {}, cancelOnError: true);
    for (var start = 0; start < bytes.length; start += _chunkSize) {
      final end = start + _chunkSize < bytes.length ? start + _chunkSize : bytes.length;
      socket.add(Uint8List.sublistView(bytes, start, end));
      await socket.flush().timeout(sendTimeout);
    }
    await socket.close().timeout(const Duration(seconds: 2), onTimeout: () {});
  } catch (error) {
    throw _failure(target, port, error);
  } finally {
    socket?.destroy();
  }
}

/// Opens and closes a connection to the printer. Returns how long the
/// connection took. Used by the Test connection button.
Future<Duration> checkNetworkPrinter({
  required String host,
  required int port,
  Duration timeout = const Duration(seconds: 4),
}) async {
  final target = host.trim();
  _checkTarget(target, port);
  final watch = Stopwatch()..start();
  Socket? socket;
  try {
    socket = await Socket.connect(target, port, timeout: timeout);
    watch.stop();
    return watch.elapsed;
  } catch (error) {
    throw _failure(target, port, error);
  } finally {
    socket?.destroy();
  }
}
