import 'dart:convert';
import 'dart:io';

import 'package:flutter_file_dialog/flutter_file_dialog.dart';
import 'package:path_provider/path_provider.dart';

/// Encapsulates exporting indexed Telegram channel data as formatted JSON.
class ExportService {
  const ExportService();

  static const JsonEncoder _encoder = JsonEncoder.withIndent('  ');

  /// Writes [data] as indented JSON to a temporary file and prompts the user
  /// to save it via the platform file dialog.
  ///
  /// Returns the saved file path, or `null` if the user cancelled the dialog.
  Future<String?> exportChannelJson({
    required String fileName,
    required Map<String, dynamic> data,
  }) async {
    final String normalizedName = _normalizeFileName(fileName);
    final Directory tempDir = await getTemporaryDirectory();
    final File tempFile = File(
      '${tempDir.path}${Platform.pathSeparator}$normalizedName',
    );

    try {
      final String encodedJson = _encoder.convert(data);
      await tempFile.writeAsString(encodedJson, flush: true);

      return await FlutterFileDialog.saveFile(
        params: SaveFileDialogParams(
          sourceFilePath: tempFile.path,
          fileName: normalizedName,
          mimeTypesFilter: const <String>['application/json'],
        ),
      );
    } finally {
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
    }
  }

  String _normalizeFileName(String rawName) {
    final String sanitized = rawName
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final String baseName = sanitized.isEmpty ? 'tgcrawl_export' : sanitized;
    return baseName.toLowerCase().endsWith('.json')
        ? baseName
        : '$baseName.json';
  }
}
