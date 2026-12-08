import 'dart:convert';

import 'package:file_picker/file_picker.dart';

Future<List<Map<String, String>>> pickBotDocumentUploads({
  required int existingCount,
  required int existingBytes,
}) async {
  final result = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: ['pdf', 'txt', 'md', 'csv', 'json', 'html', 'xml'],
  );
  if (result.isEmpty) return const [];
  if (existingCount + result.length > 5) {
    throw const FormatException('Maksymalnie 5 załączników na bota, rolę lub skill.');
  }

  final additions = <Map<String, String>>[];
  var totalBytes = existingBytes;
  for (final file in result) {
    final length = await file.length();
    if (length != null && length > 2 * 1024 * 1024) {
      throw const FormatException('Każdy załącznik może mieć do 2 MB.');
    }
    final bytes = await file.readAsBytes();
    if (bytes.isEmpty || bytes.length > 2 * 1024 * 1024) {
      throw const FormatException('Każdy załącznik może mieć do 2 MB.');
    }
    totalBytes = (totalBytes + bytes.length).toInt();
    if (totalBytes > 10 * 1024 * 1024) {
      throw const FormatException(
        'Łączny rozmiar załączników może wynosić do 10 MB.',
      );
    }
    additions.add({'name': file.name, 'data': base64Encode(bytes)});
  }
  return additions;
}
