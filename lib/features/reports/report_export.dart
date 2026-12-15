import 'dart:convert';
import 'dart:typed_data';

import 'package:file_saver/file_saver.dart';
import 'package:flutter/material.dart';

import '../../core/logic/csv_codec.dart';
import '../../core/supabase/error_text.dart';
import '../../core/widgets/widgets.dart';

/// Saves rows as a CSV file the owner can open in a spreadsheet. The file
/// starts with a byte order mark so Bangla names show correctly.
Future<void> saveReportCsv(BuildContext context, String name, List<List<String>> rows) async {
  await runWithToast(
    context,
    () async {
      final text = CsvCodec.encode(rows, bom: true);
      await FileSaver.instance.saveFile(
        name: name,
        bytes: Uint8List.fromList(utf8.encode(text)),
        ext: 'csv',
        mimeType: MimeType.csv,
      );
    },
    onError: friendlyError,
    successMessage: 'Report saved.',
  );
}
