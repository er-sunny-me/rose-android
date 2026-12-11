/// MCP (Model Context Protocol) client + LAN server for Rose (Update 5).
///
/// Two directions, both spec-shaped Streamable HTTP (JSON-RPC 2.0):
///
/// 1. **Client** — Rose connects to external MCP servers the user adds
///    (name + URL + optional bearer token), lists their tools and calls
///    them. External calls are confirm-tier by default; the user may mark
///    a specific tool trusted. Results are untrusted data and pass
///    through the injection guard before reaching the model or UI.
/// 2. **Server** — OFF by default. When the user turns it on, Rose serves
///    a small safe-first tool set on the LAN (`POST /mcp`) so a PC agent
///    can ask for the morning brief, battery, macros, etc. Bearer token
///    on every request, private-IP sources only, rate limited, auto-off
///    timer, and anything that acts on the phone (run_macro, speak_text,
///    open_app) still needs an on-phone confirm card. No shell, no
///    arbitrary tap/type, no payment/OTP tools — ever.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'action_safety.dart';
import 'injection_guard.dart';

/// Protocol versions this implementation speaks, newest first.
const List<String> mcpSupportedProtocolVersions = [
  '2025-11-25',
  '2025-06-18',
  '2025-03-26',
];

const String mcpClientName = 'rose-android';
const String mcpServerName = 'rose-android';
const String mcpVersion = '1.4.0';

// ---------------------------------------------------------------------------
// JSON-RPC helpers
// ---------------------------------------------------------------------------

Map<String, dynamic> jsonRpcRequest(
  Object id,
  String method, [
  Map<String, dynamic>? params,
]) => {'jsonrpc': '2.0', 'id': id, 'method': method, 'params': ?params};

Map<String, dynamic> jsonRpcNotification(
  String method, [
  Map<String, dynamic>? params,
]) => {'jsonrpc': '2.0', 'method': method, 'params': ?params};

Map<String, dynamic> jsonRpcResult(Object? id, Object? result) => {
  'jsonrpc': '2.0',
  'id': id,
  'result': result,
};

Map<String, dynamic> jsonRpcError(
  Object? id,
  int code,
  String message, [
  Object? data,
]) => {
  'jsonrpc': '2.0',
  'id': id,
  'error': {'code': code, 'message': message, 'data': ?data},
};

class McpRpcError implements Exception {
  final int code;
  final String message;
  const McpRpcError(this.code, this.message);
  @override
  String toString() => 'MCP error $code: $message';
}

/// Parse a Streamable HTTP response body: either one JSON object or an
/// SSE stream (`data:` lines) whose messages include the response with
/// the matching [id]. Returns the decoded JSON-RPC message map.
Map<String, dynamic>? parseMcpResponseBody(String body, Object id) {
  final trimmed = body.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.startsWith('{')) {
    final decoded = jsonDecode(trimmed);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  }
  // SSE: collect data: payloads, prefer the one whose id matches.
  Map<String, dynamic>? fallback;
  for (final line in trimmed.split('\n')) {
    final clean = line.trim();
    if (!clean.startsWith('data:')) continue;
    final payload = clean.substring(5).trim();
    if (payload.isEmpty || payload == '[DONE]') continue;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        if (map['id'] == id) return map;
        if (map.containsKey('result') || map.containsKey('error')) {
          fallback ??= map;
        }
      }
    } catch (_) {
      // Ignore keep-alive / non-JSON data lines.
    }
  }
  return fallback;
}

/// Extract `result` from a JSON-RPC message, throwing [McpRpcError] on
/// an error object.
Map<String, dynamic> mcpResultOf(Map<String, dynamic>? message) {
  if (message == null) {
    throw const McpRpcError(-32000, 'Server ne khaali jawab diya.');
  }
  final error = message['error'];
  if (error is Map) {
    throw McpRpcError(
      (error['code'] as num?)?.toInt() ?? -32000,
      error['message']?.toString() ?? 'Unknown MCP error',
    );
  }
  final result = message['result'];
  if (result is Map) return Map<String, dynamic>.from(result);
  return {'value': result};
}

// ---------------------------------------------------------------------------
// Models
// ---------------------------------------------------------------------------

class McpRemoteTool {
  final String name;
  final String description;
  final Map<String, dynamic> inputSchema;

  const McpRemoteTool({
    required this.name,
    this.description = '',
    this.inputSchema = const {'type': 'object'},
  });

  factory McpRemoteTool.fromJson(Map<String, dynamic> json) => McpRemoteTool(
    name: json['name']?.toString() ?? '',
    description: json['description']?.toString() ?? '',
    inputSchema: json['inputSchema'] is Map
        ? Map<String, dynamic>.from(json['inputSchema'] as Map)
        : const {'type': 'object'},
  );

  Map<String, dynamic> toJson() => {
    'name': name,
    'description': description,
    'inputSchema': inputSchema,
  };
}

/// A user-added external MCP server. [token] lives only in memory and in
/// the Keystore-backed secure store; it is never written to public prefs.
class McpServerConfig {
  final String id;
  final String name;
  final String url;
  final bool enabled;

  /// Tools the user explicitly trusts (no confirm card). Everything else
  /// asks first.
  final Set<String> trustedTools;

  /// Tools the user switched off; Rose will not call them.
  final Set<String> disabledTools;

  final String token;

  const McpServerConfig({
    required this.id,
    required this.name,
    required this.url,
    this.enabled = true,
    this.trustedTools = const {},
    this.disabledTools = const {},
    this.token = '',
  });

  McpServerConfig copyWith({
    String? name,
    String? url,
    bool? enabled,
    Set<String>? trustedTools,
    Set<String>? disabledTools,
    String? token,
  }) => McpServerConfig(
    id: id,
    name: name ?? this.name,
    url: url ?? this.url,
    enabled: enabled ?? this.enabled,
    trustedTools: trustedTools ?? this.trustedTools,
    disabledTools: disabledTools ?? this.disabledTools,
    token: token ?? this.token,
  );

  Map<String, dynamic> toPublicJson() => {
    'id': id,
    'name': name,
    'url': url,
    'enabled': enabled,
    'trustedTools': trustedTools.toList(),
    'disabledTools': disabledTools.toList(),
  };

  factory McpServerConfig.fromPublicJson(
    Map<String, dynamic> json, {
    String token = '',
  }) => McpServerConfig(
    id: json['id']?.toString() ?? '',
    name: json['name']?.toString() ?? 'MCP server',
    url: json['url']?.toString() ?? '',
    enabled: json['enabled'] != false,
    trustedTools: ((json['trustedTools'] as List?) ?? const [])
        .map((e) => e.toString())
        .toSet(),
    disabledTools: ((json['disabledTools'] as List?) ?? const [])
        .map((e) => e.toString())
        .toSet(),
    token: token,
  );

  String get secretKey => 'mcp_token_$id';
}

class McpConfigStore {
  static String encode(List<McpServerConfig> servers) =>
      jsonEncode(servers.map((s) => s.toPublicJson()).toList());

  static List<McpServerConfig> decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      return decoded
          .whereType<Map>()
          .map(
            (m) => McpServerConfig.fromPublicJson(Map<String, dynamic>.from(m)),
          )
          .where((s) => s.id.isNotEmpty && s.url.isNotEmpty)
          .toList();
    } catch (_) {
      return [];
    }
  }
}

// ---------------------------------------------------------------------------
// Network safety helpers
// ---------------------------------------------------------------------------

/// True for loopback / RFC1918 private / link-local IPv4, ::1 and
/// unique-local/link-local IPv6 addresses.
bool isPrivateIp(String ip) {
  final clean = ip.trim().toLowerCase();
  if (clean == '::1' || clean == 'localhost') return true;
  if (clean.startsWith('fe80:') ||
      clean.startsWith('fc') ||
      clean.startsWith('fd')) {
    // fe80::/10 link-local, fc00::/7 unique-local (approximation is fine:
    // public IPv6 does not start with these prefixes in practice here).
    if (clean.contains(':')) return true;
  }
  final parts = clean.split('.');
  if (parts.length != 4) return false;
  final nums = parts.map(int.tryParse).toList();
  if (nums.any((n) => n == null || n < 0 || n > 255)) return false;
  final a = nums[0]!, b = nums[1]!;
  return a == 10 ||
      a == 127 ||
      (a == 172 && b >= 16 && b <= 31) ||
      (a == 192 && b == 168) ||
      (a == 169 && b == 254);
}

/// HTTPS anywhere; plain HTTP only to LAN/local hosts (same rule as the
/// PC bridge), so tokens never cross the internet in cleartext.
bool isAllowedMcpUri(Uri uri) {
  final scheme = uri.scheme.toLowerCase();
  if (scheme == 'https') return uri.host.isNotEmpty;
  if (scheme != 'http') return false;
  final host = uri.host.toLowerCase();
  if (host == 'localhost' || host.endsWith('.local')) return true;
  return isPrivateIp(host);
}

/// Constant-time string comparison for bearer tokens.
bool constantTimeEquals(String a, String b) {
  final aBytes = utf8.encode(a);
  final bBytes = utf8.encode(b);
  var diff = aBytes.length ^ bBytes.length;
  final len = max(aBytes.length, bBytes.length);
  for (var i = 0; i < len; i++) {
    final av = i < aBytes.length ? aBytes[i] : 0;
    final bv = i < bBytes.length ? bBytes[i] : 0;
    diff |= av ^ bv;
  }
  return diff == 0;
}

String generateMcpToken([Random? random]) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
  return 'rose_${base64UrlEncode(bytes).replaceAll('=', '')}';
}

/// Simple sliding-window rate limiter keyed by client IP.
class McpRateLimiter {
  final int maxRequests;
  final Duration window;
  final Map<String, List<DateTime>> _hits = {};

  McpRateLimiter({
    this.maxRequests = 60,
    this.window = const Duration(minutes: 1),
  });

  bool allow(String key, [DateTime? now]) {
    final at = now ?? DateTime.now();
    final list = _hits.putIfAbsent(key, () => []);
    list.removeWhere((t) => at.difference(t) > window);
    if (list.length >= maxRequests) return false;
    list.add(at);
    return true;
  }
}

// ---------------------------------------------------------------------------
// External-call safety
// ---------------------------------------------------------------------------

/// Safety classification for calling a tool on an external MCP server.
class McpExternalSafety {
  static final RegExp _blockedPattern = RegExp(
    r'\b(pay|payment|transfer|send[_ ]?money|upi|otp|pin|password|'
    r'bank|checkout|purchase|delete[_ ]?account|factory[_ ]?reset)\b',
    caseSensitive: false,
  );
  static final RegExp _otpArgsPattern = RegExp(
    r'\b(otp|one[- ]time|verification\s*code|upi\s*pin|password)\b\D{0,24}\d{4,8}',
    caseSensitive: false,
  );

  /// Short, redacted one-line summary of arguments for the confirm card.
  static String summarizeArgs(Map<String, dynamic> args) {
    if (args.isEmpty) return 'koi arguments nahi';
    final parts = <String>[];
    for (final entry in args.entries) {
      var value = entry.value?.toString() ?? '';
      value = InjectionGuard.redactSensitive(value).$1;
      if (value.length > 60) value = '${value.substring(0, 60)}…';
      parts.add('${entry.key}: $value');
      if (parts.length >= 4) break;
    }
    return parts.join(', ');
  }

  static SafetyDecision classify({
    required String serverName,
    required String toolName,
    required Map<String, dynamic> args,
    required bool trusted,
  }) {
    final summary =
        'MCP tool chalao: $serverName → $toolName (${summarizeArgs(args)})';
    final argsJson = jsonEncode(args);
    if (_blockedPattern.hasMatch(toolName.replaceAll('_', ' ')) ||
        _otpArgsPattern.hasMatch(argsJson)) {
      return SafetyDecision(
        toolName: 'mcp_call_tool',
        tier: ActionTier.blocked,
        reason:
            'Payment/OTP/password type ke external MCP tools Rose nahi '
            'chalati. Ye kaam khud karo.',
        summary: summary,
        alwaysConfirm: true,
      );
    }
    if (trusted) {
      return SafetyDecision(
        toolName: 'mcp_call_tool',
        tier: ActionTier.safe,
        reason: 'User ne is MCP tool ko trusted mark kiya hai.',
        summary: summary,
      );
    }
    return SafetyDecision(
      toolName: 'mcp_call_tool',
      tier: ActionTier.confirm,
      reason:
          'Bahar ke MCP server ka tool hai — pehle confirm karo ki '
          'server aur arguments sahi hain.',
      summary: summary,
      alwaysConfirm: true,
    );
  }
}

// ---------------------------------------------------------------------------
// Client (Rose → external MCP servers)
// ---------------------------------------------------------------------------

class McpClientException implements Exception {
  final String message;
  const McpClientException(this.message);
  @override
  String toString() => message;
}

class McpConnectionInfo {
  final String protocolVersion;
  final String serverName;
  final String serverVersion;
  final List<McpRemoteTool> tools;
  const McpConnectionInfo({
    required this.protocolVersion,
    required this.serverName,
    required this.serverVersion,
    required this.tools,
  });
}

class McpClient {
  final http.Client _http;
  final Duration timeout;
  int _nextId = 1;

  McpClient({http.Client? client, this.timeout = const Duration(seconds: 15)})
    : _http = client ?? http.Client();

  Uri _endpoint(McpServerConfig config) {
    var raw = config.url.trim();
    if (!raw.startsWith('http://') && !raw.startsWith('https://')) {
      raw = 'http://$raw';
    }
    final uri = Uri.tryParse(raw);
    if (uri == null || uri.host.isEmpty) {
      throw const McpClientException(
        'MCP server ka URL sahi nahi hai. Example: http://192.168.1.10:8765/mcp',
      );
    }
    if (!isAllowedMcpUri(uri)) {
      throw const McpClientException(
        'Bahar ke server ke liye HTTPS chahiye. Plain HTTP sirf ghar ke '
        'LAN (192.168.x.x) par chalega, taaki token leak na ho.',
      );
    }
    return uri;
  }

  Map<String, String> _headers(McpServerConfig config, String? sessionId) => {
    'Content-Type': 'application/json',
    'Accept': 'application/json, text/event-stream',
    'MCP-Protocol-Version': mcpSupportedProtocolVersions.first,
    if (config.token.trim().isNotEmpty)
      'Authorization': 'Bearer ${config.token.trim()}',
    if (sessionId != null && sessionId.isNotEmpty) 'Mcp-Session-Id': sessionId,
  };

  Future<http.Response> _post(
    McpServerConfig config,
    Map<String, dynamic> body,
    String? sessionId,
  ) async {
    try {
      return await _http
          .post(
            _endpoint(config),
            headers: _headers(config, sessionId),
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw McpClientException(
        '"${config.name}" ne jawab nahi diya (timeout). Server on hai? '
        'Phone aur server ek hi Wi-Fi par hain?',
      );
    } on SocketException {
      throw McpClientException(
        '"${config.name}" tak pahunch nahi paayi. URL/IP check karo aur '
        'dekho server chal raha hai ya nahi.',
      );
    } on McpClientException {
      rethrow;
    } catch (e) {
      throw McpClientException('MCP connection fail: $e');
    }
  }

  void _checkStatus(McpServerConfig config, http.Response resp) {
    if (resp.statusCode == 401 || resp.statusCode == 403) {
      throw McpClientException(
        '"${config.name}" ne token reject kar diya. Sahi bearer token '
        'daalo.',
      );
    }
    if (resp.statusCode >= 400) {
      throw McpClientException(
        '"${config.name}" ne error diya (HTTP ${resp.statusCode}).',
      );
    }
  }

  /// initialize + notifications/initialized; returns (info, sessionId).
  Future<(Map<String, dynamic>, String?)> _initialize(
    McpServerConfig config,
  ) async {
    final id = _nextId++;
    final resp = await _post(
      config,
      jsonRpcRequest(id, 'initialize', {
        'protocolVersion': mcpSupportedProtocolVersions.first,
        'capabilities': <String, dynamic>{},
        'clientInfo': {'name': mcpClientName, 'version': mcpVersion},
      }),
      null,
    );
    _checkStatus(config, resp);
    final sessionId =
        resp.headers['mcp-session-id'] ?? resp.headers['Mcp-Session-Id'];
    final result = mcpResultOf(parseMcpResponseBody(resp.body, id));
    // Best-effort initialized notification; stateless servers answer 202.
    try {
      await _post(
        config,
        jsonRpcNotification('notifications/initialized'),
        sessionId,
      );
    } catch (_) {
      // Some minimal servers reject notifications; tools may still work.
    }
    return (result, sessionId);
  }

  Future<Map<String, dynamic>> _call(
    McpServerConfig config,
    String method,
    Map<String, dynamic> params,
    String? sessionId,
  ) async {
    final id = _nextId++;
    final resp = await _post(
      config,
      jsonRpcRequest(id, method, params),
      sessionId,
    );
    _checkStatus(config, resp);
    return mcpResultOf(parseMcpResponseBody(resp.body, id));
  }

  /// Test connection and fetch the tool list in one go.
  Future<McpConnectionInfo> testConnection(McpServerConfig config) async {
    final (init, sessionId) = await _initialize(config);
    final tools = await _listTools(config, sessionId);
    final serverInfo = init['serverInfo'] is Map
        ? Map<String, dynamic>.from(init['serverInfo'] as Map)
        : const <String, dynamic>{};
    return McpConnectionInfo(
      protocolVersion:
          init['protocolVersion']?.toString() ??
          mcpSupportedProtocolVersions.first,
      serverName: serverInfo['name']?.toString() ?? config.name,
      serverVersion: serverInfo['version']?.toString() ?? '',
      tools: tools,
    );
  }

  Future<List<McpRemoteTool>> _listTools(
    McpServerConfig config,
    String? sessionId,
  ) async {
    final result = await _call(config, 'tools/list', {}, sessionId);
    final raw = result['tools'];
    if (raw is! List) return [];
    return raw
        .whereType<Map>()
        .map((m) => McpRemoteTool.fromJson(Map<String, dynamic>.from(m)))
        .where((t) => t.name.isNotEmpty)
        .toList();
  }

  Future<List<McpRemoteTool>> listTools(McpServerConfig config) async {
    final (_, sessionId) = await _initialize(config);
    return _listTools(config, sessionId);
  }

  /// Call one external tool. Returns the raw MCP result map
  /// ({content, structuredContent?, isError?}); caller sanitizes.
  Future<Map<String, dynamic>> callTool(
    McpServerConfig config,
    String toolName,
    Map<String, dynamic> args,
  ) async {
    final (_, sessionId) = await _initialize(config);
    return _call(config, 'tools/call', {
      'name': toolName,
      'arguments': args,
    }, sessionId);
  }

  /// Flatten an MCP tool result into readable text.
  static String resultText(Map<String, dynamic> result) {
    final parts = <String>[];
    final content = result['content'];
    if (content is List) {
      for (final item in content.whereType<Map>()) {
        final text = item['text']?.toString();
        if (text != null && text.isNotEmpty) parts.add(text);
      }
    }
    if (parts.isEmpty && result['structuredContent'] != null) {
      parts.add(jsonEncode(result['structuredContent']));
    }
    if (parts.isEmpty) parts.add(jsonEncode(result));
    return parts.join('\n');
  }
}

// ---------------------------------------------------------------------------
// Server (PC agents → Rose), safe-first tool set
// ---------------------------------------------------------------------------

/// Phone capabilities exposed over MCP. Implemented by the controller
/// using the same paths as voice tools, so safety behaviour matches.
abstract class McpPhoneTools {
  Future<Map<String, dynamic>> morningBrief();
  Future<Map<String, dynamic>> triageNotifications(int limit);
  Future<Map<String, dynamic>> deviceStatus();
  Future<Map<String, dynamic>> listMacros();
  Future<Map<String, dynamic>> runMacro(String name);
  Future<Map<String, dynamic>> speakText(String text);
  Future<Map<String, dynamic>> openApp(String app);
}

typedef McpConfirmHandler = Future<bool> Function(SafetyDecision decision);

/// Pure JSON-RPC handler for Rose's MCP server. Transport (HTTP, auth,
/// rate limit) lives in [McpLanServer]; this class is unit-testable.
class McpServerCore {
  final McpPhoneTools phone;
  final McpConfirmHandler confirm;

  /// When true, speak_text runs without a confirm card (user toggle).
  final bool Function() speakTrusted;

  McpServerCore({
    required this.phone,
    required this.confirm,
    required this.speakTrusted,
  });

  static const Set<String> readOnlyTools = {
    'get_morning_brief',
    'triage_notifications',
    'get_device_status',
    'list_macros',
  };

  static const Set<String> confirmTools = {
    'run_macro',
    'speak_text',
    'open_app',
  };

  static List<Map<String, dynamic>> toolDefinitions() => [
    {
      'name': 'get_morning_brief',
      'description':
          'Hinglish Morning Brief: triaged notifications (important first, '
          'creator alerts, promo separated), reminders, battery and a '
          'ready spokenScript. OTP/banking details are masked.',
      'inputSchema': {'type': 'object', 'properties': {}},
      'annotations': {'readOnlyHint': true},
    },
    {
      'name': 'triage_notifications',
      'description':
          'Recent notifications triaged into Important / Normal / Promo '
          'with priority scores. Read-only; OTP/banking masked.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'limit': {
            'type': 'integer',
            'description': 'Max notifications to scan (default 40).',
          },
        },
      },
      'annotations': {'readOnlyHint': true},
    },
    {
      'name': 'get_device_status',
      'description':
          'Battery percentage, charging, Wi-Fi/Bluetooth, ringer, volume, '
          'screen/lock state and current app.',
      'inputSchema': {'type': 'object', 'properties': {}},
      'annotations': {'readOnlyHint': true},
    },
    {
      'name': 'list_macros',
      'description':
          'List recorded macros/skills (name, trigger phrases, step count, '
          'safety tier). Read-only.',
      'inputSchema': {'type': 'object', 'properties': {}},
      'annotations': {'readOnlyHint': true},
    },
    {
      'name': 'run_macro',
      'description':
          'Run a recorded macro by name. Requires the user to tap Allow on '
          'a confirm card ON THE PHONE; macro safety tiers still apply '
          '(blocked payment/OTP steps refuse).',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'name': {'type': 'string', 'description': 'Macro name.'},
        },
        'required': ['name'],
      },
      'annotations': {'readOnlyHint': false},
    },
    {
      'name': 'speak_text',
      'description':
          'Make Rose speak text aloud on the phone (Hindi TTS). Requires '
          'on-phone confirmation unless the user enabled trusted speak.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'text': {'type': 'string', 'description': 'Text to speak.'},
        },
        'required': ['text'],
      },
      'annotations': {'readOnlyHint': false},
    },
    {
      'name': 'open_app',
      'description':
          'Open an app on the phone by name. Requires on-phone '
          'confirmation; banking/UPI apps also keep their biometric gate.',
      'inputSchema': {
        'type': 'object',
        'properties': {
          'app': {'type': 'string', 'description': 'App name, e.g. YouTube.'},
        },
        'required': ['app'],
      },
      'annotations': {'readOnlyHint': false},
    },
  ];

  Map<String, dynamic> _toolResult(
    Map<String, dynamic> data, {
    bool isError = false,
  }) {
    final text =
        data['spokenScript']?.toString() ??
        data['message']?.toString() ??
        data['error']?.toString() ??
        jsonEncode(data);
    return {
      'content': [
        {'type': 'text', 'text': text},
      ],
      'structuredContent': data,
      'isError': isError || data['ok'] == false,
    };
  }

  SafetyDecision _decisionFor(String tool, Map<String, dynamic> args) {
    final summary = switch (tool) {
      'run_macro' => 'PC se macro chalao: ${args['name'] ?? ''}',
      'speak_text' =>
        'PC se Rose ko bulwao: "${(args['text']?.toString() ?? '').length > 80 ? '${args['text'].toString().substring(0, 80)}…' : args['text'] ?? ''}"',
      'open_app' => 'PC se app kholo: ${args['app'] ?? ''}',
      _ => 'PC se MCP tool: $tool',
    };
    return SafetyDecision(
      toolName: 'mcp_server_$tool',
      tier: ActionTier.confirm,
      reason: 'Bahar (PC) se aaya MCP request hai — phone par confirm karo.',
      summary: summary,
      alwaysConfirm: true,
    );
  }

  /// Handle one JSON-RPC request. Returns the `result` value.
  /// Throws [McpRpcError] for protocol-level errors.
  Future<Map<String, dynamic>> handle(
    String method,
    Map<String, dynamic> params,
  ) async {
    switch (method) {
      case 'initialize':
        final requested = params['protocolVersion']?.toString();
        return {
          'protocolVersion': mcpSupportedProtocolVersions.contains(requested)
              ? requested
              : mcpSupportedProtocolVersions.first,
          'capabilities': {
            'tools': {'listChanged': false},
          },
          'serverInfo': {'name': mcpServerName, 'version': mcpVersion},
          'instructions':
              'Rose Android phone tools. Read-only tools run directly; '
              'run_macro, speak_text and open_app need the user to tap '
              'Allow on the phone. No shell/tap/type/payment tools exist.',
        };
      case 'ping':
        return {};
      case 'tools/list':
        return {'tools': toolDefinitions()};
      case 'prompts/list':
        return {'prompts': []};
      case 'resources/list':
        return {'resources': []};
      case 'tools/call':
        return _callTool(params);
      default:
        throw McpRpcError(-32601, 'Method not found: $method');
    }
  }

  Future<Map<String, dynamic>> _callTool(Map<String, dynamic> params) async {
    final name = params['name']?.toString() ?? '';
    final args = params['arguments'] is Map
        ? Map<String, dynamic>.from(params['arguments'] as Map)
        : <String, dynamic>{};

    if (!readOnlyTools.contains(name) && !confirmTools.contains(name)) {
      return _toolResult({
        'ok': false,
        'error':
            'Ye tool Rose par hai hi nahi: $name. Sirf ye hain: '
            '${[...readOnlyTools, ...confirmTools].join(', ')}. '
            'Shell, tap, type, payment jaise tools jaan-bujh kar nahi diye.',
      }, isError: true);
    }

    if (confirmTools.contains(name)) {
      final needsCard = !(name == 'speak_text' && speakTrusted());
      if (needsCard) {
        final allowed = await confirm(_decisionFor(name, args));
        if (!allowed) {
          return _toolResult({
            'ok': false,
            'error':
                'User ne phone par Deny kar diya (ya confirm card ka '
                'time khatam ho gaya). Dobara try mat karo.',
          }, isError: true);
        }
      }
    }

    try {
      final data = switch (name) {
        'get_morning_brief' => await phone.morningBrief(),
        'triage_notifications' => await phone.triageNotifications(
          ((args['limit'] as num?)?.toInt() ?? 40).clamp(1, 100),
        ),
        'get_device_status' => await phone.deviceStatus(),
        'list_macros' => await phone.listMacros(),
        'run_macro' => await phone.runMacro(args['name']?.toString() ?? ''),
        'speak_text' => await phone.speakText(args['text']?.toString() ?? ''),
        'open_app' => await phone.openApp(args['app']?.toString() ?? ''),
        _ => {'ok': false, 'error': 'Unknown tool'},
      };
      return _toolResult(data);
    } catch (e) {
      return _toolResult({
        'ok': false,
        'error': 'Tool fail ho gaya: $e',
      }, isError: true);
    }
  }
}

class McpLogEntry {
  final DateTime time;
  final String ip;
  final String tool;
  final bool allowed;
  final String note;
  const McpLogEntry({
    required this.time,
    required this.ip,
    required this.tool,
    required this.allowed,
    this.note = '',
  });
}

/// LAN HTTP transport for [McpServerCore]. OFF unless started from UI.
class McpLanServer {
  final McpServerCore core;
  final String Function() tokenProvider;
  final void Function(McpLogEntry entry)? onLog;
  final void Function()? onAutoOff;
  final McpRateLimiter _rateLimiter = McpRateLimiter();

  HttpServer? _server;
  Timer? _autoOffTimer;
  DateTime? _startedAt;
  DateTime? _autoOffAt;

  McpLanServer({
    required this.core,
    required this.tokenProvider,
    this.onLog,
    this.onAutoOff,
  });

  bool get isRunning => _server != null;
  int? get port => _server?.port;
  DateTime? get startedAt => _startedAt;
  DateTime? get autoOffAt => _autoOffAt;

  static Future<String?> localLanIp() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );
      String? fallback;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          if (isPrivateIp(addr.address)) {
            if (addr.address.startsWith('192.168.')) return addr.address;
            fallback ??= addr.address;
          }
        }
      }
      return fallback;
    } catch (_) {
      return null;
    }
  }

  Future<void> start({required int port, required Duration autoOff}) async {
    if (_server != null) return;
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server = server;
    _startedAt = DateTime.now();
    _autoOffAt = _startedAt!.add(autoOff);
    _autoOffTimer?.cancel();
    _autoOffTimer = Timer(autoOff, () async {
      await stop();
      onAutoOff?.call();
    });
    server.listen(_handle, onError: (_) {});
  }

  Future<void> stop() async {
    _autoOffTimer?.cancel();
    _autoOffTimer = null;
    final server = _server;
    _server = null;
    _startedAt = null;
    _autoOffAt = null;
    await server?.close(force: true);
  }

  void _log(String ip, String tool, bool allowed, [String note = '']) {
    onLog?.call(
      McpLogEntry(
        time: DateTime.now(),
        ip: ip,
        tool: tool,
        allowed: allowed,
        note: note,
      ),
    );
  }

  Future<void> _sendJson(
    HttpRequest request,
    int status,
    Map<String, dynamic> body,
  ) async {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  Future<void> _handle(HttpRequest request) async {
    final ip = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    try {
      if (request.uri.path != '/mcp') {
        await _sendJson(
          request,
          404,
          jsonRpcError(null, -32601, 'Sirf POST /mcp hai.'),
        );
        return;
      }
      if (request.method == 'GET') {
        // No server-initiated stream; spec allows 405 here.
        request.response.statusCode = 405;
        request.response.headers.set('Allow', 'POST');
        await request.response.close();
        return;
      }
      if (request.method != 'POST') {
        request.response.statusCode = 405;
        await request.response.close();
        return;
      }
      if (!isPrivateIp(ip)) {
        _log(ip, '-', false, 'LAN ke bahar ka IP');
        await _sendJson(
          request,
          403,
          jsonRpcError(null, -32001, 'Sirf ghar ke LAN se allowed hai.'),
        );
        return;
      }
      final auth = request.headers.value('authorization') ?? '';
      final presented = auth.toLowerCase().startsWith('bearer ')
          ? auth.substring(7).trim()
          : '';
      final expected = tokenProvider();
      if (expected.isEmpty || !constantTimeEquals(presented, expected)) {
        _log(ip, '-', false, 'Galat/missing token');
        await _sendJson(
          request,
          401,
          jsonRpcError(null, -32001, 'Bearer token chahiye.'),
        );
        return;
      }
      if (!_rateLimiter.allow(ip)) {
        _log(ip, '-', false, 'Rate limit');
        await _sendJson(
          request,
          429,
          jsonRpcError(null, -32002, 'Bahut zyada requests — thoda ruko.'),
        );
        return;
      }

      final bodyBytes = await request
          .fold<List<int>>(<int>[], (acc, chunk) => acc..addAll(chunk))
          .timeout(const Duration(seconds: 10));
      if (bodyBytes.length > 256 * 1024) {
        await _sendJson(
          request,
          413,
          jsonRpcError(null, -32600, 'Request bahut bada hai.'),
        );
        return;
      }
      Map<String, dynamic> message;
      try {
        final decoded = jsonDecode(utf8.decode(bodyBytes));
        if (decoded is! Map) throw const FormatException('not object');
        message = Map<String, dynamic>.from(decoded);
      } catch (_) {
        await _sendJson(
          request,
          400,
          jsonRpcError(null, -32700, 'Parse error: JSON sahi nahi hai.'),
        );
        return;
      }

      final method = message['method']?.toString() ?? '';
      final id = message['id'];
      final params = message['params'] is Map
          ? Map<String, dynamic>.from(message['params'] as Map)
          : <String, dynamic>{};

      if (id == null) {
        // Notification (e.g. notifications/initialized): 202, no body.
        request.response.statusCode = 202;
        await request.response.close();
        return;
      }

      final toolName = method == 'tools/call'
          ? (params['name']?.toString() ?? 'tools/call')
          : method;
      try {
        final result = await core.handle(method, params);
        final isError = result['isError'] == true;
        _log(ip, toolName, !isError, isError ? 'Tool error/deny' : '');
        await _sendJson(request, 200, jsonRpcResult(id, result));
      } on McpRpcError catch (e) {
        _log(ip, toolName, false, e.message);
        await _sendJson(request, 200, jsonRpcError(id, e.code, e.message));
      }
    } catch (_) {
      try {
        await _sendJson(
          request,
          500,
          jsonRpcError(null, -32603, 'Internal error'),
        );
      } catch (_) {}
    }
  }
}

/// Copyable curl example for the PC demo. [token] is included only when
/// the user explicitly reveals/copies it in the UI.
String mcpCurlExample(String url, String token) {
  final shown = token.isEmpty ? '<TOKEN>' : token;
  return 'curl -X POST $url \\\n'
      '  -H "Authorization: Bearer $shown" \\\n'
      '  -H "Content-Type: application/json" \\\n'
      '  -H "Accept: application/json, text/event-stream" \\\n'
      '  -d \'{"jsonrpc":"2.0","id":1,"method":"tools/call",'
      '"params":{"name":"get_morning_brief","arguments":{}}}\'';
}

/// Desktop MCP client config snippet (Streamable HTTP server entry).
String mcpDesktopConfigJson(String url, String token) {
  final shown = token.isEmpty ? '<TOKEN>' : token;
  return const JsonEncoder.withIndent('  ').convert({
    'mcpServers': {
      'rose-phone': {
        'url': url,
        'headers': {'Authorization': 'Bearer $shown'},
      },
    },
  });
}
