// Sending bytes to a network printer. A browser cannot open a raw TCP
// connection, so the web build gets a stand-in that says so plainly; every
// other platform uses dart:io.
export 'printer_transport_web.dart' if (dart.library.io) 'printer_transport_io.dart';
