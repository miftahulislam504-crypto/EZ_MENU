import 'dart:typed_data';

import 'printing_logic.dart';

/// False in a browser: it cannot open a network or Bluetooth printer.
bool get canSendToNetworkPrinter => false;

Future<void> sendToNetworkPrinter({
  required String host,
  required int port,
  required Uint8List bytes,
  Duration connectTimeout = const Duration(seconds: 5),
  Duration sendTimeout = const Duration(seconds: 20),
}) async {
  throw const PrintTransportException(browserCannotSendMessage);
}

Future<Duration> checkNetworkPrinter({
  required String host,
  required int port,
  Duration timeout = const Duration(seconds: 4),
}) async {
  throw const PrintTransportException(browserCannotSendMessage);
}
