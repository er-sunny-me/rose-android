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
