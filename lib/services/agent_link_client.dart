import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Client for the Agent Link protocol v1 (see rose-pc docs/agent-link.md):
/// phone -> PC agent over the private Tailscale network.
///
/// Plain HTTP is only allowed to tailnet (100.64.0.0/10), LAN,
/// localhost, *.local and *.ts.net (MagicDNS) hosts. Public hosts
/// require HTTPS. The pairing token travels only in the
/// Authorization header and is never logged.
class AgentLinkClient {
  static const String peerName = 'rose-android';
  static const int defaultPort = 8767;

  static bool isAllowedHost(String host) {
    final h = host.toLowerCase();
    if (h == 'localhost' || h == '::1') return true;
    if (h.endsWith('.local') || h.endsWith('.ts.net')) return true;
    final parts = h.split('.');
    if (parts.length == 4) {
      final nums = parts.map(int.tryParse).toList();
      if (nums.every((n) => n != null && n >= 0 && n <= 255)) {
        final a = nums[0]!;
        final b = nums[1]!;
        if (a == 10) return true; // LAN
        if (a == 192 && b == 168) return true; // LAN
        if (a == 172 && b >= 16 && b <= 31) return true; // LAN
        if (a == 127) return true; // loopback
        if (a == 100 && b >= 64 && b <= 127) return true; // Tailscale 100.64.0.0/10
      }
    }
    return false;
  }

  static bool isAllowedUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme == 'https') return true;
    if (scheme != 'http') return false;
    return isAllowedHost(uri.host);
  }

  /// Accepts "100.117.140.80", "xyz.tail1234.ts.net",
  /// "http://100.117.140.80:8767" etc. Adds http:// and the default
  /// Agent Link port when missing. Returns '' for empty input.
  static String normalizeBase(String raw) {
    var u = raw.trim();
    if (u.isEmpty) return '';
    if (!u.startsWith('http://') && !u.startsWith('https://')) {
      u = 'http://$u';
    }
    while (u.endsWith('/')) {
      u = u.substring(0, u.length - 1);
    }
    final uri = Uri.tryParse(u);
    if (uri == null || uri.host.isEmpty) return u;
    if (!uri.hasPort) {
      u = uri.replace(port: defaultPort).toString();
      while (u.endsWith('/')) {
        u = u.substring(0, u.length - 1);
      }
    }
    return u;
  }

  static Map<String, String> _headers(String token, {bool json = false}) {
    return {
      if (json) 'Content-Type': 'application/json',
      if (token.trim().isNotEmpty)
        'Authorization': 'Bearer ${token.trim()}',
    };
  }

  static Map<String, dynamic> _configError(String base) {
    if (base.isEmpty) {
      return {
        'ok': false,
        'error':
            'PC Agent Link set nahi hai. Settings -> PC Agent Link mein PC ka Tailscale IP aur pairing token daalein.',
      };
    }
    return {
      'ok': false,
      'error':
          'Ye address allowed nahi hai. Sirf Tailscale (100.x / .ts.net), LAN ya localhost par HTTP chalega; public address ke liye HTTPS chahiye.',
    };
  }

  static Map<String, dynamic> _httpError(int statusCode, String body) {
    if (statusCode == 401) {
      return {
        'ok': false,
        'statusCode': statusCode,
        'error':
            'Pairing token galat hai (401). PC par Settings -> Agent Link se naya token generate karke yahan daalein.',
      };
    }
    if (statusCode == 429) {
      return {
        'ok': false,
        'statusCode': statusCode,
        'error': 'PC agent ne rate-limit laga diya (429). Ek minute ruk kar try karein.',
      };
    }
    String detail = '';
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map && parsed['error'] != null) {
        detail = parsed['error'].toString();
      }
    } catch (_) {}
    return {
      'ok': false,
      'statusCode': statusCode,
      'error': 'PC agent HTTP $statusCode${detail.isEmpty ? '' : ': $detail'}',
    };
  }

  static Map<String, dynamic> _networkError(Object e) {
    if (e is TimeoutException) {
      return {
        'ok': false,
        'error':
            'PC agent ne time par jawab nahi diya (timeout). PC on hai? Tailscale dono par connected hai? Agent Link switch PC par ON hai?',
      };
    }
    if (e is SocketException) {
      return {
        'ok': false,
        'error':
            'PC agent tak pahuncha nahi ja saka. Check karein: phone par Tailscale app connected, PC on, aur PC Settings -> Agent Link ON.',
      };
    }
    return {'ok': false, 'error': 'PC agent error: $e'};
  }

  static Future<Map<String, dynamic>> _get(
    String base,
    String path,
    String token, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final uri = Uri.tryParse('$base$path');
    if (uri == null || !isAllowedUri(uri)) return _configError(base);
    try {
      final resp = await http
          .get(uri, headers: _headers(token))
          .timeout(timeout);
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        try {
          final parsed = jsonDecode(resp.body);
          if (parsed is Map<String, dynamic>) return {'ok': true, ...parsed};
        } catch (_) {}
        return {'ok': true, 'response': resp.body};
      }
      return _httpError(resp.statusCode, resp.body);
    } catch (e) {
      return _networkError(e);
    }
  }

  /// GET /agent/hello — identify the PC agent.
  static Future<Map<String, dynamic>> hello({
    required String url,
    String token = '',
  }) {
    final base = normalizeBase(url);
    if (base.isEmpty) return Future.value(_configError(base));
    return _get(base, '/agent/hello?from=$peerName', token);
  }

  /// GET /agent/status — safe live status of the PC agent.
  static Future<Map<String, dynamic>> status({
    required String url,
    String token = '',
  }) {
    final base = normalizeBase(url);
    if (base.isEmpty) return Future.value(_configError(base));
    return _get(base, '/agent/status?from=$peerName', token);
  }

  /// POST /agent/task (or /agent/message), wait inline up to 20s,
  /// then poll GET /agent/message/<id> until done/error or ~3 min.
  static Future<Map<String, dynamic>> sendTask({
    required String url,
    required String text,
    String token = '',
    bool asMessage = false,
  }) async {
    final base = normalizeBase(url);
    if (base.isEmpty) return _configError(base);
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      return {'ok': false, 'error': 'PC ko bhejne ke liye koi task/message nahi diya gaya.'};
    }
    final path = asMessage ? '/agent/message' : '/agent/task';
    final uri = Uri.tryParse('$base$path');
    if (uri == null || !isAllowedUri(uri)) return _configError(base);
    try {
      final resp = await http
          .post(
            uri,
            headers: _headers(token, json: true),
            body: jsonEncode({
              'from': peerName,
              if (asMessage) 'text': trimmed else 'task': trimmed,
              'waitSeconds': 20,
            }),
          )
          .timeout(const Duration(seconds: 30));
      if (resp.statusCode != 200 && resp.statusCode != 202) {
        return _httpError(resp.statusCode, resp.body);
      }
      Map<String, dynamic> job;
      try {
        final parsed = jsonDecode(resp.body);
        job = parsed is Map<String, dynamic> ? parsed : <String, dynamic>{};
      } catch (_) {
        return {'ok': true, 'response': resp.body};
      }
      // Poll while the PC agent is still working.
      final id = job['id']?.toString() ?? '';
      var waited = 0;
      while (job['status'] == 'running' && id.isNotEmpty && waited < 180) {
        await Future<void>.delayed(const Duration(seconds: 3));
        waited += 3;
        final polled = await _get(
          base,
          '/agent/message/${Uri.encodeComponent(id)}?from=$peerName',
          token,
        );
        if (polled['ok'] != true) return polled;
        job = polled;
      }
      if (job['status'] == 'done') {
        return {
          'ok': true,
          'response': job['result']?.toString() ?? '',
          'pcAgent': job['peer']?.toString() ?? '',
        };
      }
      if (job['status'] == 'error') {
        return {
          'ok': false,
          'error': 'PC agent ne task fail kiya: ${job['error'] ?? 'unknown error'}',
        };
      }
      return {
        'ok': false,
        'error':
            'PC agent abhi bhi kaam kar raha hai (3 minute se zyada). PC screen par progress dekhein; task cancel nahi hua hai.',
      };
    } catch (e) {
      return _networkError(e);
    }
  }
}
