import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:tavily_dart/tavily_dart.dart';

class ResearchService {
  static Future<Map<String, dynamic>> webSearch({
    required String query,
    String mode = 'auto',
    String depth = 'advanced',
    String tavilyApiKey = '',
    String geminiApiKey = '',
    int maxResults = 6,
  }) async {
    final q = query.trim();
    if (q.isEmpty) {
      return {'ok': false, 'error': 'Search query is required'};
    }

    final normalizedMode = mode.trim().toLowerCase();
    final tvKey = tavilyApiKey.trim();
    final gemKey = geminiApiKey.trim();

    if (normalizedMode == 'tavily') {
      if (tvKey.isEmpty) {
        return {'ok': false, 'error': 'Tavily API key not set in Settings'};
      }
      return _searchTavily(q, tvKey, depth: depth, maxResults: maxResults);
    }

    if (normalizedMode == 'gemini_grounding') {
      if (gemKey.isEmpty) {
        return {'ok': false, 'error': 'Gemini API key not set in Settings'};
      }
      return _searchGeminiGrounding(q, gemKey);
    }

    if (normalizedMode == 'free_fallback') {
      return _searchFreeFallback(q, maxResults: maxResults);
    }

    // Auto mode: Tavily -> Gemini Google Search Grounding -> Free DDG + Wikipedia
    if (tvKey.isNotEmpty) {
      final tvRes = await _searchTavily(
        q,
        tvKey,
        depth: depth,
        maxResults: maxResults,
      );
      if (tvRes['ok'] == true) return tvRes;
    }

    if (gemKey.isNotEmpty) {
      final gemRes = await _searchGeminiGrounding(q, gemKey);
      if (gemRes['ok'] == true) return gemRes;
    }

    return _searchFreeFallback(q, maxResults: maxResults);
  }

  static Future<Map<String, dynamic>> _searchTavily(
    String query,
    String apiKey, {
    String depth = 'advanced',
    int maxResults = 6,
  }) async {
    final client = TavilyClient();
    try {
      final resp = await client
          .search(
            request: SearchRequest(
              apiKey: apiKey,
              query: query,
              searchDepth: depth.toLowerCase() == 'basic'
                  ? SearchRequestSearchDepth.basic
                  : SearchRequestSearchDepth.advanced,
              includeAnswer: true,
              maxResults: maxResults.clamp(1, 10),
            ),
          )
          .timeout(const Duration(seconds: 22));

      return {
        'ok': true,
        'provider': 'tavily',
        'query': resp.query,
        'answer': resp.answer,
        'results': resp.results
            .map((r) => {
                  'title': r.title,
                  'url': r.url,
                  'content': r.content,
                  'score': r.score,
                })
            .toList(),
      };
    } catch (e) {
      return {'ok': false, 'provider': 'tavily', 'error': e.toString()};
    } finally {
      client.endSession();
    }
  }

  static Future<Map<String, dynamic>> _searchGeminiGrounding(
    String query,
    String geminiApiKey, {
    String model = 'gemini-2.5-flash',
  }) async {
    try {
      final uri = Uri.parse(
        'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=${Uri.encodeQueryComponent(geminiApiKey)}',
      );
      Map<String, dynamic> buildPayload(bool withThinking) => {
            'contents': [
              {
                'parts': [
                  {
                    'text':
                        'Search Google deeply and synthesize a structured, accurate, up-to-date, fact-checked answer with verified numbers, dates, comparisons, and nuances for: $query'
                  }
                ]
              }
            ],
            'tools': [
              {'google_search': {}}
            ],
            'generationConfig': {
              'temperature': 0.2,
              'maxOutputTokens': 1536,
              if (withThinking) 'thinkingConfig': {'thinkingBudget': 4096},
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
        return {
          'ok': false,
          'provider': 'gemini_grounding',
          'error': 'HTTP ${resp.statusCode}: ${resp.body}',
        };
      }

      final data = jsonDecode(resp.body) as Map<String, dynamic>;
      final candidates = (data['candidates'] as List?) ?? [];
      if (candidates.isEmpty) {
        return {'ok': false, 'provider': 'gemini_grounding', 'error': 'No candidates'};
      }
      final first = candidates.first as Map;
      final parts = ((first['content'] as Map?)?['parts'] as List?) ?? [];
      final answer = parts
          .whereType<Map>()
          .map((p) => p['text']?.toString() ?? '')
          .join('\n')
          .trim();

      final grounding = first['groundingMetadata'] as Map?;
      final chunks = (grounding?['groundingChunks'] as List?) ?? [];
      final sources = <Map<String, dynamic>>[];
      for (final c in chunks) {
        if (c is Map && c['web'] is Map) {
          final w = c['web'] as Map;
          sources.add({
            'title': w['title']?.toString() ?? '',
            'url': w['uri']?.toString() ?? '',
          });
        }
      }

      return {
        'ok': true,
        'provider': 'gemini_grounding',
        'query': query,
        'answer': answer,
        'results': sources,
      };
    } catch (e) {
      return {'ok': false, 'provider': 'gemini_grounding', 'error': e.toString()};
    }
  }

  static Future<Map<String, dynamic>> _searchFreeFallback(
    String query, {
    int maxResults = 6,
  }) async {
    final results = <Map<String, dynamic>>[];

    // 1. DuckDuckGo HTML search (no API key required)
    try {
      final ddgUri = Uri.parse(
        'https://html.duckduckgo.com/html/?q=${Uri.encodeQueryComponent(query)}',
      );
      final resp = await http.get(
        ddgUri,
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/126.0 Safari/537.36',
        },
      ).timeout(const Duration(seconds: 12));

      if (resp.statusCode == 200) {
        final linkMatches = RegExp(
          r'<a[^>]*class="result__a"[^>]*href="([^"]+)"[^>]*>([\s\S]*?)</a>',
          caseSensitive: false,
        ).allMatches(resp.body);
        final snipMatches = RegExp(
          r'class="result__snippet"[^>]*>([\s\S]*?)</a>',
          caseSensitive: false,
        ).allMatches(resp.body).toList();

        var idx = 0;
        for (final m in linkMatches) {
          if (results.length >= maxResults) break;
          var href = _decodeEntities(m.group(1) ?? '');
          final uddg = Uri.tryParse(href.startsWith('//') ? 'https:$href' : href)
              ?.queryParameters['uddg'];
          if (uddg != null && uddg.isNotEmpty) {
            href = uddg;
          }
          final title = _stripHtml(m.group(2) ?? '');
          final snippet =
              idx < snipMatches.length ? _stripHtml(snipMatches[idx].group(1) ?? '') : '';
          idx++;
          if (title.isNotEmpty && href.startsWith('http')) {
            results.add({
              'title': title,
              'url': href,
              'content': snippet,
            });
          }
        }
      }
    } catch (_) {}

    // 2. Wikipedia open search + summary (always free fallback/supplement)
    String? wikiSummary;
    try {
      final wikiUri = Uri.parse(
        'https://en.wikipedia.org/w/api.php?action=opensearch&search=${Uri.encodeQueryComponent(query)}&limit=2&namespace=0&format=json',
      );
      final wResp = await http.get(wikiUri).timeout(const Duration(seconds: 8));
      if (wResp.statusCode == 200) {
        final arr = jsonDecode(wResp.body) as List;
        if (arr.length >= 4 && arr[1] is List && (arr[1] as List).isNotEmpty) {
          final title = (arr[1] as List).first.toString();
          final url = (arr[3] as List).isNotEmpty ? (arr[3] as List).first.toString() : '';
          final sumUri = Uri.parse(
            'https://en.wikipedia.org/api/rest_v1/page/summary/${Uri.encodeComponent(title.replaceAll(' ', '_'))}',
          );
          final sResp = await http.get(sumUri).timeout(const Duration(seconds: 8));
          if (sResp.statusCode == 200) {
            final sJson = jsonDecode(sResp.body) as Map<String, dynamic>;
            wikiSummary = sJson['extract']?.toString();
            if (wikiSummary != null && wikiSummary.isNotEmpty) {
              results.add({
                'title': 'Wikipedia: $title',
                'url': url,
                'content': wikiSummary,
              });
            }
          }
        }
      }
    } catch (_) {}

    if (results.isEmpty) {
      return {
        'ok': false,
        'provider': 'free_fallback',
        'error': 'No search results retrieved from DuckDuckGo or Wikipedia.',
      };
    }

    return {
      'ok': true,
      'provider': 'duckduckgo_wikipedia_free',
      'query': query,
      'answer': wikiSummary,
      'results': results,
    };
  }

  static Future<Map<String, dynamic>> fetchWebpage({
    required String url,
    String tavilyApiKey = '',
    int maxChars = 12000,
  }) async {
    final target = url.trim();
    if (!target.startsWith('http://') && !target.startsWith('https://')) {
      return {'ok': false, 'error': 'Valid http/https URL required'};
    }

    final tvKey = tavilyApiKey.trim();
    if (tvKey.isNotEmpty) {
      try {
        final resp = await http
            .post(
              Uri.parse('https://api.tavily.com/extract'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'api_key': tvKey,
                'urls': [target],
              }),
            )
            .timeout(const Duration(seconds: 20));
        if (resp.statusCode == 200) {
          final data = jsonDecode(resp.body) as Map<String, dynamic>;
          final list = (data['results'] as List?) ?? [];
          if (list.isNotEmpty && list.first is Map) {
            final raw = (list.first as Map)['raw_content']?.toString() ?? '';
            if (raw.trim().length > 80) {
              return {
                'ok': true,
                'provider': 'tavily_extract',
                'url': target,
                'content': raw.length > maxChars ? raw.substring(0, maxChars) : raw,
              };
            }
          }
        }
      } catch (_) {}
    }

    // Free direct HTTP + clean HTML text extractor
    try {
      final resp = await http.get(
        Uri.parse(target),
        headers: {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 15) AppleWebKit/537.36 Chrome/126.0 Mobile Safari/537.36',
          'Accept': 'text/html,application/xhtml+xml,text/plain,application/json',
        },
      ).timeout(const Duration(seconds: 15));

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        final contentType = resp.headers['content-type'] ?? '';
        var text = contentType.contains('html')
            ? _extractReadableHtml(resp.body)
            : resp.body.trim();
        if (text.length >= 250) {
          return {
            'ok': true,
            'provider': 'direct_http',
            'url': target,
            'content': text.length > maxChars ? text.substring(0, maxChars) : text,
          };
        }
      }
    } catch (_) {}

    // Jina Reader fallback (free markdown extractor for JS/SPA pages)
    try {
      final jinaResp = await http
          .get(Uri.parse('https://r.jina.ai/$target'))
          .timeout(const Duration(seconds: 18));
      if (jinaResp.statusCode == 200 && jinaResp.body.trim().isNotEmpty) {
        final body = jinaResp.body.trim();
        return {
          'ok': true,
          'provider': 'jina_reader_free',
          'url': target,
          'content': body.length > maxChars ? body.substring(0, maxChars) : body,
        };
      }
    } catch (e) {
      return {'ok': false, 'url': target, 'error': e.toString()};
    }

    return {'ok': false, 'url': target, 'error': 'Could not extract readable text from URL'};
  }

  static String _extractReadableHtml(String html) {
    var cleaned = html
        .replaceAll(RegExp(r'<script[\s\S]*?</script>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<style[\s\S]*?</style>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<noscript[\s\S]*?</noscript>', caseSensitive: false), ' ')
        .replaceAll(RegExp(r'<svg[\s\S]*?</svg>', caseSensitive: false), ' ');
    cleaned = cleaned.replaceAll(
      RegExp(r'</(p|div|li|h[1-6]|tr|br|article|section)>', caseSensitive: false),
      '\n',
    );
    return _stripHtml(cleaned)
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static String _stripHtml(String input) {
    return _decodeEntities(input.replaceAll(RegExp(r'<[^>]+>'), ' '))
        .replaceAll(RegExp(r'[ \t\r]+'), ' ')
        .replaceAll(RegExp(r' *\n *'), '\n')
        .trim();
  }

  static String _decodeEntities(String s) {
    return s
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&apos;', "'")
        .replaceAll('&nbsp;', ' ');
  }
}
