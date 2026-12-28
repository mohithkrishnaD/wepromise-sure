import 'dart:convert';
import 'package:http/http.dart' as http;
import 'api_config.dart';

class TransfersService {
  final http.Client _client;

  TransfersService({http.Client? client}) : _client = client ?? http.Client();

  Future<Map<String, dynamic>> createTransfer({
    required String accessToken,
    required String fromAccountId,
    required String toAccountId,
    required String amount,
    required String date,
    String? idempotencyKey,
  }) async {
    final url = Uri.parse('${ApiConfig.baseUrl}/api/v1/transfers');
    final body = {
      'transfer': {
        'from_account_id': fromAccountId,
        'to_account_id': toAccountId,
        'amount': amount,
        'date': date,
        if (idempotencyKey != null && idempotencyKey.isNotEmpty)
          'idempotency_key': idempotencyKey,
      },
    };

    try {
      final response = await _client
          .post(
            url,
            headers: {
              ...ApiConfig.getAuthHeaders(accessToken),
              'Content-Type': 'application/json',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 30));

      if (response.statusCode == 200 || response.statusCode == 201) {
        return {'success': true};
      }
      if (response.statusCode == 401) {
        return {'success': false, 'error': 'unauthorized'};
      }
      try {
        final parsed = jsonDecode(response.body) as Map<String, dynamic>;
        return {
          'success': false,
          'error': parsed['message']?.toString() ?? 'Transfer failed',
        };
      } catch (_) {
        return {
          'success': false,
          'error': 'Transfer failed (${response.statusCode})',
        };
      }
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }
}
