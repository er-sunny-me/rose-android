import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rose_agent/services/action_safety.dart';
import 'package:rose_agent/services/mcp.dart';

class _FakePhone implements McpPhoneTools {
  int macroRuns = 0;
  int speaks = 0;
  int opens = 0;

  @override
  Future<Map<String, dynamic>> morningBrief() async => {
    'ok': true,
    'spokenScript': 'Subah ka brief ready hai.',
  };

  @override
  Future<Map<String, dynamic>> triageNotifications(int limit) async => {
    'ok': true,
    'limit': limit,
  };

  @override
  Future<Map<String, dynamic>> deviceStatus() async => {
    'ok': true,
    'batteryPercent': 87,
  };

  @override
  Future<Map<String, dynamic>> listMacros() async => {
    'ok': true,
    'macros': [
      {'name': 'Video mode'},
    ],
  };

  @override
  Future<Map<String, dynamic>> runMacro(String name) async {
    macroRuns++;
    return {'ok': true, 'message': 'Macro "$name" chal gaya.'};
  }

  @override
  Future<Map<String, dynamic>> speakText(String text) async {
    speaks++;
    return {'ok': true, 'message': 'Bol diya: $text'};
  }

  @override
  Future<Map<String, dynamic>> openApp(String app) async {
    opens++;
    return {'ok': true, 'message': '$app khul gaya.'};
  }
}

McpServerCore _core(_FakePhone phone, {required bool allow}) => McpServerCore(
  phone: phone,
  confirm: (_) async => allow,
  speakTrusted: () => false,
);

void main() {
  group('JSON-RPC helpers', () {
    test('encode request/notification/result/error', () {
      expect(jsonRpcRequest(1, 'ping')['method'], 'ping');
      expect(jsonRpcNotification('notifications/initialized'), {
        'jsonrpc': '2.0',
        'method': 'notifications/initialized',
      });
      expect(jsonRpcResult(2, {'a': 1})['result'], {'a': 1});
      expect(jsonRpcError(3, -32601, 'no')['error']['code'], -32601);
    });

    test('parse plain JSON and SSE bodies', () {
      final plain = parseMcpResponseBody(
        jsonEncode(jsonRpcResult(1, {'ok': true})),
        1,
      );
      expect(plain?['result'], {'ok': true});

      final sse =
          'event: message\n'
          'data: ${jsonEncode(jsonRpcNotification('notifications/progress'))}\n\n'
          'event: message\n'
          'data: ${jsonEncode(jsonRpcResult(7, {'done': true}))}\n\n';
      final parsed = parseMcpResponseBody(sse, 7);
      expect(parsed?['result'], {'done': true});
    });

    test('mcpResultOf throws on error object', () {
      expect(
        () => mcpResultOf(jsonRpcError(1, -32602, 'bad params')),
        throwsA(isA<McpRpcError>()),
      );
    });
  });

  group('network safety helpers', () {
    test('private IP detection', () {
      expect(isPrivateIp('192.168.1.10'), isTrue);
      expect(isPrivateIp('10.0.0.5'), isTrue);
      expect(isPrivateIp('172.16.0.1'), isTrue);
      expect(isPrivateIp('127.0.0.1'), isTrue);
      expect(isPrivateIp('8.8.8.8'), isFalse);
      expect(isPrivateIp('172.32.0.1'), isFalse);
    });

    test('allowed URIs: https anywhere, http LAN only', () {
      expect(isAllowedMcpUri(Uri.parse('https://example.com/mcp')), isTrue);
      expect(
        isAllowedMcpUri(Uri.parse('http://192.168.1.10:8765/mcp')),
        isTrue,
      );
      expect(isAllowedMcpUri(Uri.parse('http://example.com/mcp')), isFalse);
    });

    test('constant-time compare + token generation', () {
      expect(constantTimeEquals('rose_abc', 'rose_abc'), isTrue);
      expect(constantTimeEquals('rose_abc', 'rose_abd'), isFalse);
      expect(constantTimeEquals('rose_abc', 'rose_ab'), isFalse);
      expect(generateMcpToken(), startsWith('rose_'));
    });

    test('rate limiter blocks after max', () {
      final limiter = McpRateLimiter(maxRequests: 3);
      final now = DateTime(2026, 12, 11);
      expect(limiter.allow('1.2.3.4', now), isTrue);
      expect(limiter.allow('1.2.3.4', now), isTrue);
      expect(limiter.allow('1.2.3.4', now), isTrue);
      expect(limiter.allow('1.2.3.4', now), isFalse);
      expect(limiter.allow('5.6.7.8', now), isTrue);
    });
  });

  group('external safety', () {
    test('untrusted tool is confirm, trusted is safe', () {
      final confirm = McpExternalSafety.classify(
        serverName: 'PC',
        toolName: 'get_weather',
        args: {'city': 'Kolkata'},
        trusted: false,
      );
      expect(confirm.tier, ActionTier.confirm);
      expect(confirm.summary, contains('PC → get_weather'));

      final trusted = McpExternalSafety.classify(
        serverName: 'PC',
        toolName: 'get_weather',
        args: {},
        trusted: true,
      );
      expect(trusted.tier, ActionTier.safe);
    });

    test('payment/OTP tools and args are blocked even if trusted', () {
      final pay = McpExternalSafety.classify(
        serverName: 'PC',
        toolName: 'pay_now',
        args: {},
        trusted: true,
      );
      expect(pay.tier, ActionTier.blocked);

      final otp = McpExternalSafety.classify(
        serverName: 'PC',
        toolName: 'submit_form',
        args: {'note': 'my otp is 482913'},
        trusted: true,
      );
      expect(otp.tier, ActionTier.blocked);
    });

    test('ActionSafety defaults: list safe, call confirm', () {
      expect(ActionSafety.classify('mcp_list_tools', {}).tier, ActionTier.safe);
      expect(
        ActionSafety.classify('mcp_call_tool', {
          'server': 'PC',
          'tool': 'x',
        }).tier,
        ActionTier.confirm,
      );
    });
  });

  group('config store', () {
    test('public JSON never contains the token', () {
      const config = McpServerConfig(
        id: 'a',
        name: 'PC',
        url: 'http://192.168.1.10:8765/mcp',
        token: 'super-secret',
        trustedTools: {'get_weather'},
      );
      final encoded = McpConfigStore.encode([config]);
      expect(encoded, isNot(contains('super-secret')));
      final decoded = McpConfigStore.decode(encoded);
      expect(decoded.single.trustedTools, {'get_weather'});
      expect(decoded.single.token, isEmpty);
    });
  });

  group('client against fake HTTP server', () {
    McpClient fakeClient({bool sse = false}) {
      final mock = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final method = body['method']?.toString();
        final id = body['id'];
        expect(request.headers['Accept'], contains('text/event-stream'));
        if (method == 'notifications/initialized') {
          return http.Response('', 202);
        }
        Map<String, dynamic> result;
        switch (method) {
          case 'initialize':
            result = {
              'protocolVersion': '2025-06-18',
              'capabilities': {'tools': {}},
              'serverInfo': {'name': 'fake-pc', 'version': '2.0'},
            };
          case 'tools/list':
            result = {
              'tools': [
                {
                  'name': 'get_weather',
                  'description': 'Weather batao',
                  'inputSchema': {
                    'type': 'object',
                    'properties': {
                      'city': {'type': 'string'},
                    },
                  },
                },
              ],
            };
          case 'tools/call':
            final params = body['params'] as Map;
            result = {
              'content': [
                {'type': 'text', 'text': 'Mausam saaf hai: ${params['name']}'},
              ],
              'isError': false,
            };
          default:
            return http.Response(
              jsonEncode(jsonRpcError(id, -32601, 'nope')),
              200,
            );
        }
        final payload = jsonEncode(jsonRpcResult(id, result));
        if (sse) {
          return http.Response(
            'event: message\ndata: $payload\n\n',
            200,
            headers: {'content-type': 'text/event-stream'},
          );
        }
        return http.Response(
          payload,
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      return McpClient(client: mock);
    }

    const config = McpServerConfig(
      id: 'a',
      name: 'PC',
      url: 'http://192.168.1.10:8765/mcp',
      token: 'tok',
    );

    test('testConnection lists tools', () async {
      final info = await fakeClient().testConnection(config);
      expect(info.serverName, 'fake-pc');
      expect(info.protocolVersion, '2025-06-18');
      expect(info.tools.single.name, 'get_weather');
    });

    test('callTool works over JSON and SSE', () async {
      for (final sse in [false, true]) {
        final result = await fakeClient(sse: sse)
            .callTool(config, 'get_weather', {'city': 'Kolkata'});
        expect(McpClient.resultText(result), contains('Mausam saaf hai'));
      }
    });

    test('public HTTP URL is refused before any request', () async {
      const bad = McpServerConfig(
        id: 'b',
        name: 'Bad',
        url: 'http://example.com/mcp',
      );
      expect(
        () => fakeClient().listTools(bad),
        throwsA(isA<McpClientException>()),
      );
    });
  });

  group('server core', () {
    test('initialize negotiates version, tools/list shape', () async {
      final core = _core(_FakePhone(), allow: true);
      final init = await core.handle('initialize', {
        'protocolVersion': '2025-03-26',
      });
      expect(init['protocolVersion'], '2025-03-26');
      expect(init['serverInfo']['name'], 'rose-android');

      final list = await core.handle('tools/list', {});
      final tools = (list['tools'] as List).cast<Map>();
      expect(tools.map((t) => t['name']), contains('get_morning_brief'));
      expect(tools.every((t) => t['inputSchema'] is Map), isTrue);
      // No dangerous tools, ever.
      final names = tools.map((t) => t['name'].toString()).join(' ');
      expect(names, isNot(contains('shell')));
      expect(names, isNot(contains('tap')));
    });

    test('read-only call runs without confirm', () async {
      final core = _core(_FakePhone(), allow: false);
      final result = await core.handle('tools/call', {
        'name': 'get_device_status',
        'arguments': {},
      });
      expect(result['isError'], isFalse);
      expect((result['structuredContent'] as Map)['batteryPercent'], 87);
    });

    test('run_macro is gated by on-phone confirm', () async {
      final phone = _FakePhone();
      final denied = await _core(phone, allow: false).handle('tools/call', {
        'name': 'run_macro',
        'arguments': {'name': 'Video mode'},
      });
      expect(denied['isError'], isTrue);
      expect(phone.macroRuns, 0);

      final allowed = await _core(phone, allow: true).handle('tools/call', {
        'name': 'run_macro',
        'arguments': {'name': 'Video mode'},
      });
      expect(allowed['isError'], isFalse);
      expect(phone.macroRuns, 1);
    });

    test('unknown tool and method handling', () async {
      final core = _core(_FakePhone(), allow: true);
      final result = await core.handle('tools/call', {
        'name': 'run_shell',
        'arguments': {'command': 'rm -rf /'},
      });
      expect(result['isError'], isTrue);
      expect(
        () => core.handle('sampling/createMessage', {}),
        throwsA(isA<McpRpcError>()),
      );
      expect(await core.handle('ping', {}), isEmpty);
    });
  });

  group('LAN server transport', () {
    test('auth, notification 202, GET 405, tools/call', () async {
      final phone = _FakePhone();
      final logs = <McpLogEntry>[];
      final server = McpLanServer(
        core: _core(phone, allow: true),
        tokenProvider: () => 'rose_test_token',
        onLog: logs.add,
      );
      await server.start(port: 0, autoOff: const Duration(minutes: 5));
      addTearDown(server.stop);
      final base = 'http://127.0.0.1:${server.port}/mcp';
      final client = http.Client();
      addTearDown(client.close);

      // No token -> 401.
      final noAuth = await client.post(
        Uri.parse(base),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(jsonRpcRequest(1, 'ping')),
      );
      expect(noAuth.statusCode, 401);

      Map<String, String> headers() => {
        'Content-Type': 'application/json',
        'Accept': 'application/json, text/event-stream',
        'Authorization': 'Bearer rose_test_token',
      };

      // Notification -> 202 empty.
      final notif = await client.post(
        Uri.parse(base),
        headers: headers(),
        body: jsonEncode(jsonRpcNotification('notifications/initialized')),
      );
      expect(notif.statusCode, 202);

      // GET -> 405 (no server stream).
      final get = await client.get(Uri.parse(base), headers: headers());
      expect(get.statusCode, 405);

      // Real client round-trip against Rose's own server.
      final roseClient = McpClient();
      const config = McpServerConfig(
        id: 'self',
        name: 'Rose',
        url: '',
        token: 'rose_test_token',
      );
      final info = await roseClient.testConnection(config.copyWith(url: base));
      expect(info.serverName, 'rose-android');
      expect(info.tools.map((t) => t.name), contains('run_macro'));

      final brief = await roseClient.callTool(
        config.copyWith(url: base),
        'get_morning_brief',
        {},
      );
      expect(McpClient.resultText(brief), contains('brief'));

      expect(logs.any((l) => !l.allowed), isTrue); // the 401 was logged
      expect(
        logs.any((l) => l.tool == 'get_morning_brief' && l.allowed),
        isTrue,
      );
      // Token never appears in logs.
      expect(logs.map((l) => l.note).join(), isNot(contains('rose_test')));
    });

    test('curl + desktop snippets carry placeholder by default', () {
      expect(mcpCurlExample('http://x/mcp', ''), contains('<TOKEN>'));
      expect(mcpDesktopConfigJson('http://x/mcp', ''), contains('rose-phone'));
      expect(mcpCurlExample('http://x/mcp', 'abc'), contains('Bearer abc'));
    });
  });

  test('HttpServer type is available for transport', () {
    expect(HttpServer, isNotNull);
  });
}
