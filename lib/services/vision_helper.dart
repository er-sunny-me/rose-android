import 'dart:convert';
import 'package:http/http.dart' as http;

class VisionHelper {
  static Future<String> analyzeImage({
    required String geminiApiKey,
    required String base64Jpeg,
    required String prompt,
    String modelId = 'gemini-2.5-flash',
  }) async {
    final key = geminiApiKey.trim();
    if (key.isEmpty) {
      throw Exception('Gemini API Key required for image/screenshot vision.');
    }
    final uri = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$modelId:generateContent?key=${Uri.encodeQueryComponent(key)}',
    );
    Map<String, dynamic> buildPayload(bool withThinking) => {
          'contents': [
            {
              'parts': [
                {
                  'text': prompt.trim().isEmpty
                      ? 'Carefully inspect and extract all important text, numbers, UI context, errors, and details concisely.'
                      : prompt.trim()
                },
                {
                  'inlineData': {
                    'mimeType': 'image/jpeg',
                    'data': base64Jpeg,
                  }
                }
              ]
            }
          ],
          'generationConfig': {
            'temperature': 0.2,
            'maxOutputTokens': 1024,
            if (withThinking) 'thinkingConfig': {'thinkingBudget': 2048},
          }
        };

    var resp = await http
        .post(
          uri,
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode(buildPayload(true)),
        )
        .timeout(const Duration(seconds: 35));

    if (resp.statusCode == 400) {
      resp = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode(buildPayload(false)),
          )
          .timeout(const Duration(seconds: 30));
    }

    if (resp.statusCode != 200) {
      throw Exception('Vision API ${resp.statusCode}: ${resp.body}');
    }
    final data = jsonDecode(resp.body) as Map<String, dynamic>;
    final candidates = (data['candidates'] as List?) ?? [];
    if (candidates.isEmpty) return 'No visual interpretation returned.';
    final content = (candidates.first as Map)['content'] as Map?;
    final parts = (content?['parts'] as List?) ?? [];
    final buf = StringBuffer();
    for (final p in parts) {
      if (p is Map && p['text'] != null) {
        buf.write(p['text'].toString());
      }
    }
    final out = buf.toString().trim();
    return out.isEmpty ? 'Done.' : out;
  }
}

class PcBridgeClient {
  static String _normalizeBase(String rawUrl) {
    var u = rawUrl.trim();
    if (u.isEmpty) return '';
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    return u;
  }

  static Future<Map<String, dynamic>> ping({
    required String url,
    String token = '',
  }) async {
    final base = _normalizeBase(url);
    if (base.isEmpty) {
      return {'ok': false, 'error': 'PC Bridge URL not configured in Settings'};
    }
    try {
      final resp = await http
          .get(
            Uri.parse('$base/ping'),
            headers: {
              if (token.trim().isNotEmpty) 'Authorization': 'Bearer ${token.trim()}',
            },
          )
          .timeout(const Duration(seconds: 5));
      return {
        'ok': resp.statusCode >= 200 && resp.statusCode < 300,
        'statusCode': resp.statusCode,
        'body': resp.body,
      };
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  static Future<Map<String, dynamic>> sendCommand({
    required String url,
    required String command,
    String action = 'run_task',
    String token = '',
  }) async {
    final base = _normalizeBase(url);
    if (base.isEmpty) {
      return {
        'ok': false,
        'error': 'PC Bridge URL empty. Settings -> Phone -> PC LAN Bridge mein URL daalein.'
      };
    }
    try {
      final resp = await http
          .post(
            Uri.parse('$base/command'),
            headers: {
              'Content-Type': 'application/json',
              if (token.trim().isNotEmpty) 'Authorization': 'Bearer ${token.trim()}',
            },
            body: jsonEncode({
              'action': action,
              'command': command,
            }),
          )
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        try {
          final parsed = jsonDecode(resp.body);
          if (parsed is Map<String, dynamic>) {
            return {'ok': true, ...parsed};
          }
        } catch (_) {}
        return {'ok': true, 'response': resp.body};
      }
      return {
        'ok': false,
        'statusCode': resp.statusCode,
        'error': 'PC HTTP ${resp.statusCode}: ${resp.body}',
      };
    } catch (e) {
      return {'ok': false, 'error': 'PC unreachable: $e'};
    }
  }
}
