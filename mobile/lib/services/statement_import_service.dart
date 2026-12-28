import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'api_config.dart';

class PickedDocumentFile {
  final String filename;
  final String mimeType;
  final Uint8List bytes;

  const PickedDocumentFile({
    required this.filename,
    required this.mimeType,
    required this.bytes,
  });
}

class StatementImportService {
  static const MethodChannel _channel = MethodChannel('sure_local/auto_capture');

  Future<bool> get isDocumentPickerSupported async =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<PickedDocumentFile?> pickStatementFile() async {
    if (!await isDocumentPickerSupported) return null;
    final raw = await _channel.invokeMapMethod<String, dynamic>(
      'pickDocumentFile',
    );
    if (raw == null) return null;

    final filename = raw['filename']?.toString() ?? 'statement';
    final mimeType = raw['mimeType']?.toString() ?? 'application/octet-stream';
    final rawBytes = raw['bytes'];
    if (rawBytes is! Uint8List || rawBytes.isEmpty) return null;

    return PickedDocumentFile(
      filename: filename,
      mimeType: mimeType,
      bytes: rawBytes,
    );
  }

  Future<Map<String, dynamic>> uploadStatement({
    required String accessToken,
    required PickedDocumentFile file,
    String importType = 'TransactionImport',
    String? accountId,
    String? pdfPassword,
    bool autoPublish = true,
  }) async {
    final uri = Uri.parse('${ApiConfig.baseUrl}/api/v1/imports');
    final request = http.MultipartRequest('POST', uri);
    request.headers.addAll(ApiConfig.getAuthHeaders(accessToken));
    request.fields['type'] = importType;
    request.fields['publish'] = autoPublish ? 'true' : 'false';
    if (accountId != null && accountId.isNotEmpty) {
      request.fields['account_id'] = accountId;
    }
    if (pdfPassword != null && pdfPassword.isNotEmpty) {
      request.fields['pdf_password'] = pdfPassword;
    }

    request.files.add(
      http.MultipartFile.fromBytes(
        'file',
        file.bytes,
        filename: file.filename,
      ),
    );

    final streamed = await request.send().timeout(const Duration(seconds: 60));
    final body = await streamed.stream.bytesToString();
    Map<String, dynamic> decoded = const {};
    try {
      decoded = jsonDecode(body) as Map<String, dynamic>;
    } catch (_) {}

    if (streamed.statusCode == 200 || streamed.statusCode == 201) {
      final data = decoded['data'] as Map<String, dynamic>? ?? decoded;
      final stats = data['stats'] as Map<String, dynamic>? ?? const {};
      return {
        'success': true,
        'id': data['id']?.toString(),
        'status': data['status']?.toString(),
        'rowsCount': stats['rows_count'] ?? 0,
        'validRowsCount': stats['valid_rows_count'] ?? 0,
      };
    }

    return {
      'success': false,
      'error': decoded['message']?.toString() ??
          decoded['error']?.toString() ??
          'Import failed (HTTP ${streamed.statusCode})',
    };
  }
}
