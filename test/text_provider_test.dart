import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rose_agent/models/agent_models.dart';
import 'package:rose_agent/services/text_brain_client.dart';
import 'package:rose_agent/services/text_provider.dart';

String chatReply(String content) => jsonEncode({
  'choices': [
    {
      'message': {'role': 'assistant', 'content': content},
    },
  ],
});

void main() {
  group('presets / resolution / backward compat', () {
    test('exactly five presets in Settings order, plus Custom', () {
      expect(textProviderPresets.map((p) => p.id), [
        'gemini',
        'nvidia',
        'openrouter',
        'cloudflare',
        'zai',
      ]);
      expect(customTextProviderPreset.id, 'custom');
      for (final p in textProviderPresets) {
        expect(p.freeLimit, isNotEmpty, reason: p.id);
        expect(p.keyUrl, startsWith('https://'), reason: p.id);
      }
    });

    test('untouched settings resolve to old Mercury default', () {
      const settings = AgentSettings(inceptionApiKey: 'inc_test');
      final provider = resolveTextProvider(settings);
      expect(provider.id, 'inception');
      expect(provider.model, 'mercury-3');
      expect(provider.baseUrl, 'https://api.inceptionlabs.ai/v1');
      expect(provider.apiKey, 'inc_test');
      expect(provider.isConfigured, isTrue);
      expect(resolveFallbackTextProvider(settings), isNull);
    });

    test('pre-multi-provider save JSON keeps defaults and old keys', () {
      final settings = AgentSettings.fromJsonString(
        jsonEncode({
          'apiKey': 'gem_old',
          'modelId': 'gemini-4-live',
          'inceptionApiKey': 'inc_old',
          'inceptionModelId': 'mercury-2.5',
          'tavilyApiKey': 'tv_old',
        }),
      );
      expect(settings.textProviderId, 'inception');
      expect(settings.voiceProviderId, 'gemini');
      expect(settings.apiKey, 'gem_old');
      expect(settings.tavilyApiKey, 'tv_old');
      final provider = resolveTextProvider(settings);
      expect(provider.model, 'mercury-2.5');
      expect(provider.apiKey, 'inc_old');
    });

    test('gemini preset reuses Gemini key, text model is not Live model', () {
      const settings = AgentSettings(
        apiKey: 'gem_key',
        modelId: 'gemini-4-live',
        textProviderId: 'gemini',
      );
      final provider = resolveTextProvider(settings);
      expect(provider.apiKey, 'gem_key');
      expect(provider.model, 'gemini-2.5-flash');
      expect(
        provider.chatUri.toString(),
        'https://generativelanguage.googleapis.com/v1beta/openai'
        '/chat/completions',
      );
    });

    test('zai preset: endpoint, default model, own key', () {
      const settings = AgentSettings(
        textProviderId: 'zai',
        zAiApiKey: 'zai_key',
      );
      final provider = resolveTextProvider(settings);
      expect(provider.apiKey, 'zai_key');
      expect(provider.model, 'glm-4.7-flash');
      expect(
        provider.chatUri.toString(),
        'https://api.z.ai/api/paas/v4/chat/completions',
      );
      expect(provider.isConfigured, isTrue);
    });

    test('nvidia/openrouter keys stay separate, per-preset models', () {
      const base = AgentSettings(
        nvidiaApiKey: 'nvapi-x',
        openRouterApiKey: 'sk-or',
        textProviderModels: {
          'nvidia': 'some/nemotron',
          'openrouter': 'x/y:free',
        },
      );
      final nv = resolveTextProvider(base.copyWith(textProviderId: 'nvidia'));
      expect(nv.apiKey, 'nvapi-x');
      expect(nv.model, 'some/nemotron');
      expect(
        nv.chatUri.toString(),
        'https://integrate.api.nvidia.com/v1/chat/completions',
      );
      final or = resolveTextProvider(
        base.copyWith(textProviderId: 'openrouter'),
      );
      expect(or.apiKey, 'sk-or');
      expect(or.model, 'x/y:free');
    });

    test('nvidia without model is honestly not configured', () {
      const settings = AgentSettings(
        textProviderId: 'nvidia',
        nvidiaApiKey: 'nvapi-x',
      );
      final provider = resolveTextProvider(settings);
      expect(provider.isConfigured, isFalse);
      expect(provider.missingReason, contains('model'));
    });

    test('cloudflare needs account_id, then URL carries it', () {
      const noAccount = AgentSettings(
        textProviderId: 'cloudflare',
        cloudflareApiKey: 'cf_token',
        textProviderModels: {'cloudflare': '@cf/meta/llama'},
      );
      expect(resolveTextProvider(noAccount).isConfigured, isFalse);
      expect(
        resolveTextProvider(noAccount).missingReason,
        contains('account_id'),
      );
      final withAccount = noAccount.copyWith(cloudflareAccountId: 'acc123');
      final provider = resolveTextProvider(withAccount);
      expect(provider.isConfigured, isTrue);
      expect(
        provider.chatUri.toString(),
        'https://api.cloudflare.com/client/v4/accounts/acc123/ai/v1'
        '/chat/completions',
      );
    });

    test('custom: three formats resolve endpoint + auth headers', () {
      const base = AgentSettings(
        textProviderId: 'custom',
        customProviderApiKey: 'ck',
        customProviderModel: 'm1',
      );
      final openai = resolveTextProvider(
        base.copyWith(
          customProviderFormat: 'openai',
          customProviderBaseUrl: 'https://example.com/v1/',
        ),
      );
      expect(
        openai.chatUri.toString(),
        'https://example.com/v1/chat/completions',
      );
      expect(openai.authHeaders['Authorization'], 'Bearer ck');
      expect(openai.modelsUri.toString(), 'https://example.com/v1/models');

      final anthropic = resolveTextProvider(
        base.copyWith(
          customProviderFormat: 'anthropic',
          customProviderBaseUrl: 'https://api.anthropic.com',
        ),
      );
      expect(
        anthropic.chatUri.toString(),
        'https://api.anthropic.com/v1/messages',
      );
      expect(anthropic.authHeaders['x-api-key'], 'ck');
      expect(anthropic.authHeaders['anthropic-version'], '2023-06-01');
      expect(anthropic.modelsUri, isNull);

      final gemini = resolveTextProvider(
        base.copyWith(
          customProviderFormat: 'gemini',
          customProviderBaseUrl:
              'https://generativelanguage.googleapis.com/v1beta',
          customProviderModel: 'gemini-2.5-flash',
        ),
      );
      expect(
        gemini.chatUri.toString(),
        'https://generativelanguage.googleapis.com/v1beta/models/'
        'gemini-2.5-flash:generateContent',
      );
      expect(gemini.authHeaders['x-goog-api-key'], 'ck');
      expect(gemini.authHeaders.containsKey('Authorization'), isFalse);
      expect(gemini.modelsUri, isNull);
    });

    test('custom bad URL is rejected with honest reason', () {
      const settings = AgentSettings(
        textProviderId: 'custom',
        customProviderApiKey: 'ck',
        customProviderModel: 'm',
        customProviderBaseUrl: 'not a url',
      );
      final provider = resolveTextProvider(settings);
      expect(provider.isConfigured, isFalse);
      expect(provider.missingReason, contains('base URL'));
    });

    test('unknown provider id falls back to inception preset', () {
      const settings = AgentSettings(textProviderId: 'nope');
      expect(resolveTextProvider(settings).id, 'inception');
    });

    test('all new keys are Keystore secrets and blank in public JSON', () {
      const settings = AgentSettings(
        openAiApiKey: 'sk-openai',
        openRouterApiKey: 'sk-or',
        customProviderApiKey: 'custom-key',
        nvidiaApiKey: 'nvapi-x',
        cloudflareApiKey: 'cf',
        zAiApiKey: 'zai',
      );
      expect(
        AgentSettings.secretKeys,
        containsAll([
          'openAiApiKey',
          'openRouterApiKey',
          'customProviderApiKey',
          'nvidiaApiKey',
          'cloudflareApiKey',
          'zAiApiKey',
        ]),
      );
      final public = settings.toPublicJson();
      for (final k in AgentSettings.secretKeys) {
        expect(public[k], '', reason: k);
      }
      final restored = const AgentSettings().withSecrets(
        settings.extractSecrets(),
      );
      expect(restored.zAiApiKey, 'zai');
      expect(restored.nvidiaApiKey, 'nvapi-x');
      expect(restored.openAiApiKey, 'sk-openai');
    });

    test('fallback is Mercury first, then Gemini text', () {
      const withBoth = AgentSettings(
        textProviderId: 'zai',
        zAiApiKey: 'zai',
        inceptionApiKey: 'inc_key',
        apiKey: 'gem_key',
      );
      expect(resolveFallbackTextProvider(withBoth)?.id, 'inception');

      final mercuryOff = withBoth.copyWith(useInceptionForNonVoice: false);
      expect(resolveFallbackTextProvider(mercuryOff)?.id, 'gemini');

      const none = AgentSettings(textProviderId: 'zai', zAiApiKey: 'zai');
      expect(resolveFallbackTextProvider(none), isNull);
    });
  });

  group('test connection (mock HTTP)', () {
    test('openai format: small real request, bearer key, model', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(chatReply('OK'), 200);
      });
      const settings = AgentSettings(
        textProviderId: 'openrouter',
        openRouterApiKey: 'sk-or-secret',
        textProviderModels: {'openrouter': 'anthropic/claude-sonnet-4'},
      );
      final result = await testTextProviderConnection(
        resolveTextProvider(settings),
        client: client,
      );
      expect(result.ok, isTrue);
      expect(result.message, contains('Connection OK'));
      expect(result.message, isNot(contains('sk-or-secret')));
      expect(
        seen.url.toString(),
        'https://openrouter.ai/api/v1/chat/completions',
      );
      expect(seen.headers['Authorization'], 'Bearer sk-or-secret');
      final body = jsonDecode(seen.body) as Map<String, dynamic>;
      expect(body['model'], 'anthropic/claude-sonnet-4');
      expect(body.containsKey('tools'), isFalse);
    });

    test('anthropic format: x-api-key header, content blocks', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'OK'},
            ],
          }),
          200,
        );
      });
      const settings = AgentSettings(
        textProviderId: 'custom',
        customProviderFormat: 'anthropic',
        customProviderBaseUrl: 'https://api.anthropic.com',
        customProviderApiKey: 'sk-ant-secret',
        customProviderModel: 'claude-x',
      );
      final result = await testTextProviderConnection(
        resolveTextProvider(settings),
        client: client,
      );
      expect(result.ok, isTrue);
      expect(seen.url.toString(), 'https://api.anthropic.com/v1/messages');
      expect(seen.headers['x-api-key'], 'sk-ant-secret');
      final body = jsonDecode(seen.body) as Map<String, dynamic>;
      expect(body['max_tokens'], 8);
    });

    test('gemini format: x-goog-api-key header, candidates', () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'candidates': [
              {
                'content': {
                  'parts': [
                    {'text': 'OK'},
                  ],
                },
              },
            ],
          }),
          200,
        );
      });
      const settings = AgentSettings(
        textProviderId: 'custom',
        customProviderFormat: 'gemini',
        customProviderBaseUrl:
            'https://generativelanguage.googleapis.com/v1beta',
        customProviderApiKey: 'gem-secret',
        customProviderModel: 'gemini-2.5-flash',
      );
      final result = await testTextProviderConnection(
        resolveTextProvider(settings),
        client: client,
      );
      expect(result.ok, isTrue);
      expect(seen.headers['x-goog-api-key'], 'gem-secret');
      expect(seen.headers.containsKey('Authorization'), isFalse);
    });

    test('fail reports status and reason, key sanitized out', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {'message': 'bad key zai-secret rejected'},
          }),
          401,
        );
      });
      const settings = AgentSettings(
        textProviderId: 'zai',
        zAiApiKey: 'zai-secret',
      );
      final result = await testTextProviderConnection(
        resolveTextProvider(settings),
        client: client,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('401'));
      expect(result.message, contains('[key hidden]'));
      expect(result.message, isNot(contains('zai-secret')));
    });

    test('missing key fails without any request', () async {
      var called = false;
      final client = MockClient((request) async {
        called = true;
        return http.Response(chatReply('OK'), 200);
      });
      const settings = AgentSettings(textProviderId: 'zai');
      final result = await testTextProviderConnection(
        resolveTextProvider(settings),
        client: client,
      );
      expect(result.ok, isFalse);
      expect(called, isFalse);
    });

    test('fetch models parses ids (openai format)', () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://integrate.api.nvidia.com/v1/models',
        );
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'nvidia/nemotron'},
              {'id': 'z-ai/glm'},
              {'id': 'z-ai/glm'},
            ],
          }),
          200,
        );
      });
      const settings = AgentSettings(
        textProviderId: 'nvidia',
        nvidiaApiKey: 'nvapi-x',
      );
      final models = await fetchTextProviderModels(
        resolveTextProvider(settings),
        client: client,
      );
      expect(models, ['nvidia/nemotron', 'z-ai/glm']);
    });

    test('fetch models on anthropic format fails honestly', () async {
      const settings = AgentSettings(
        textProviderId: 'custom',
        customProviderFormat: 'anthropic',
        customProviderBaseUrl: 'https://api.anthropic.com',
        customProviderApiKey: 'k',
        customProviderModel: 'm',
      );
      await expectLater(
        fetchTextProviderModels(resolveTextProvider(settings)),
        throwsA(
          predicate<TextProviderException>(
            (e) => e.message.contains('support nahi'),
          ),
        ),
      );
    });
  });

  group('client routing + tool loop per format (mock HTTP)', () {
    test('openai format: tool loop runs, no Mercury knob', () async {
      final requests = <http.Request>[];
      var call = 0;
      final client = MockClient((request) async {
        requests.add(request);
        call++;
        if (call == 1) {
          return http.Response(
            jsonEncode({
              'choices': [
                {
                  'message': {
                    'role': 'assistant',
                    'content': null,
                    'tool_calls': [
                      {
                        'id': 'tc1',
                        'type': 'function',
                        'function': {
                          'name': 'get_screen_state',
                          'arguments': '{}',
                        },
                      },
                    ],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response(chatReply('Screen dekh liya.'), 200);
      });
      const settings = AgentSettings(
        textProviderId: 'zai',
        zAiApiKey: 'zai_key',
      );
      var toolRuns = 0;
      final reply = await TextBrainClient(httpClient: client).runAgentTask(
        settings: settings,
        provider: resolveTextProvider(settings),
        userPrompt: 'screen dekho',
        onToolCall: (name, args) async {
          toolRuns++;
          return {'ok': true};
        },
      );
      expect(reply, 'Screen dekh liya.');
      expect(toolRuns, 1);
      expect(requests, hasLength(2));
      final body = jsonDecode(requests.first.body) as Map<String, dynamic>;
      expect(body['model'], 'glm-4.7-flash');
      expect(body.containsKey('reasoning_effort'), isFalse);
      expect(body.containsKey('tools'), isTrue);
      final second = jsonDecode(requests[1].body) as Map<String, dynamic>;
      final messages = second['messages'] as List;
      expect(messages.any((m) => m is Map && m['role'] == 'tool'), isTrue);
    });

    test('anthropic format: tool_use -> tool_result round trip', () async {
      final requests = <http.Request>[];
      var call = 0;
      final client = MockClient((request) async {
        requests.add(request);
        call++;
        if (call == 1) {
          return http.Response(
            jsonEncode({
              'content': [
                {
                  'type': 'tool_use',
                  'id': 'tu1',
                  'name': 'get_screen_state',
                  'input': <String, dynamic>{},
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'content': [
              {'type': 'text', 'text': 'Ho gaya.'},
            ],
          }),
          200,
        );
      });
      const settings = AgentSettings(
        textProviderId: 'custom',
        customProviderFormat: 'anthropic',
        customProviderBaseUrl: 'https://api.anthropic.com',
        customProviderApiKey: 'sk-ant',
        customProviderModel: 'claude-x',
      );
      final reply = await TextBrainClient(httpClient: client).runAgentTask(
        settings: settings,
        provider: resolveTextProvider(settings),
        userPrompt: 'screen dekho',
        onToolCall: (name, args) async => {'ok': true},
      );
      expect(reply, 'Ho gaya.');
      final first = jsonDecode(requests.first.body) as Map<String, dynamic>;
      expect(first['system'], isNotEmpty);
      final tools = first['tools'] as List;
      expect((tools.first as Map).containsKey('input_schema'), isTrue);
      final second = jsonDecode(requests[1].body) as Map<String, dynamic>;
      final messages = second['messages'] as List;
      final last = messages.last as Map;
      expect(last['role'], 'user');
      expect((last['content'] as List).first['type'], 'tool_result');
    });

    test(
      'gemini format: functionCall -> functionResponse round trip',
      () async {
        final requests = <http.Request>[];
        var call = 0;
        final client = MockClient((request) async {
          requests.add(request);
          call++;
          if (call == 1) {
            return http.Response(
              jsonEncode({
                'candidates': [
                  {
                    'content': {
                      'parts': [
                        {
                          'functionCall': {
                            'name': 'get_screen_state',
                            'args': <String, dynamic>{},
                          },
                        },
                      ],
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'candidates': [
                {
                  'content': {
                    'parts': [
                      {'text': 'Dekh liya.'},
                    ],
                  },
                },
              ],
            }),
            200,
          );
        });
        const settings = AgentSettings(
          textProviderId: 'custom',
          customProviderFormat: 'gemini',
          customProviderBaseUrl:
              'https://generativelanguage.googleapis.com/v1beta',
          customProviderApiKey: 'gem_key',
          customProviderModel: 'gemini-2.5-flash',
        );
        final reply = await TextBrainClient(httpClient: client).runAgentTask(
          settings: settings,
          provider: resolveTextProvider(settings),
          userPrompt: 'screen dekho',
          onToolCall: (name, args) async => {'ok': true},
        );
        expect(reply, 'Dekh liya.');
        expect(requests.first.headers['x-goog-api-key'], 'gem_key');
        final first = jsonDecode(requests.first.body) as Map<String, dynamic>;
        expect(first.containsKey('systemInstruction'), isTrue);
        expect(
          ((first['tools'] as List).first as Map).containsKey(
            'functionDeclarations',
          ),
          isTrue,
        );
        final second = jsonDecode(requests[1].body) as Map<String, dynamic>;
        final contents = second['contents'] as List;
        final lastParts = (contents.last as Map)['parts'] as List;
        expect(
          (lastParts.first as Map).containsKey('functionResponse'),
          isTrue,
        );
      },
    );

    test('inception keeps reasoning_effort knob', () async {
      late Map<String, dynamic> body;
      final client = MockClient((request) async {
        body = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(chatReply('OK'), 200);
      });
      const settings = AgentSettings(inceptionApiKey: 'inc_test');
      await TextBrainClient(httpClient: client).runAgentTask(
        settings: settings,
        provider: resolveTextProvider(settings),
        userPrompt: 'hi',
        onToolCall: (name, args) async => {'ok': true},
      );
      expect(body['model'], 'mercury-3');
      expect(body['reasoning_effort'], 'high');
    });

    test('empty model reply is an honest failure, not "Done."', () async {
      final client = MockClient(
        (request) async => http.Response(chatReply(''), 200),
      );
      const settings = AgentSettings(
        textProviderId: 'zai',
        zAiApiKey: 'zai_key',
      );
      await expectLater(
        TextBrainClient(httpClient: client).runAgentTask(
          settings: settings,
          provider: resolveTextProvider(settings),
          userPrompt: 'hi',
          onToolCall: (name, args) async => {'ok': true},
        ),
        throwsA(
          predicate<TextProviderException>(
            (e) => e.canFallBack && e.message.contains('khaali'),
          ),
        ),
      );
    });
  });

  group('fallback', () {
    test(
      'primary fails before tools -> fallback runs, user notified',
      () async {
        const settings = AgentSettings(
          textProviderId: 'zai',
          zAiApiKey: 'zai_key',
          inceptionApiKey: 'inc_test',
        );
        final notices = <String>[];
        final reply = await runTextBrainWithFallback(
          primary: resolveTextProvider(settings),
          fallback: resolveFallbackTextProvider(settings),
          attempt: (provider) async {
            if (provider.id == 'zai') {
              throw const TextProviderException(
                'Z.ai API 500: boom',
                statusCode: 500,
              );
            }
            return 'Mercury se jawab';
          },
          onFallback: (from, to, reason) =>
              notices.add('${from.id}->${to.id}: $reason'),
        );
        expect(reply, 'Mercury se jawab');
        expect(notices, ['zai->inception: Z.ai API 500: boom']);
      },
    );

    test('unconfigured primary -> fallback runs with notice', () async {
      const settings = AgentSettings(
        textProviderId: 'nvidia',
        inceptionApiKey: 'inc_test',
      );
      final notices = <String>[];
      final reply = await runTextBrainWithFallback(
        primary: resolveTextProvider(settings),
        fallback: resolveFallbackTextProvider(settings),
        attempt: (provider) async => 'jawab ${provider.id}',
        onFallback: (from, to, reason) => notices.add('${from.id}->${to.id}'),
      );
      expect(reply, 'jawab inception');
      expect(notices, ['nvidia->inception']);
    });

    test(
      'failure after a tool ran -> NO fallback (no repeated action)',
      () async {
        const settings = AgentSettings(
          textProviderId: 'zai',
          zAiApiKey: 'zai_key',
          inceptionApiKey: 'inc_test',
        );
        var fallbackRan = false;
        await expectLater(
          runTextBrainWithFallback(
            primary: resolveTextProvider(settings),
            fallback: resolveFallbackTextProvider(settings),
            attempt: (provider) async {
              if (provider.id == 'zai') {
                throw const TextProviderException(
                  'mid-task fail',
                  toolCallsExecuted: 1,
                );
              }
              fallbackRan = true;
              return 'should not happen';
            },
          ),
          throwsA(isA<TextProviderException>()),
        );
        expect(fallbackRan, isFalse);
      },
    );

    test('fallback also fails -> both reasons reported', () async {
      const settings = AgentSettings(
        textProviderId: 'zai',
        zAiApiKey: 'zai_key',
        inceptionApiKey: 'inc_test',
      );
      await expectLater(
        runTextBrainWithFallback(
          primary: resolveTextProvider(settings),
          fallback: resolveFallbackTextProvider(settings),
          attempt: (provider) async =>
              throw TextProviderException('${provider.id} down'),
        ),
        throwsA(
          predicate<TextProviderException>(
            (e) =>
                e.message.contains('zai down') &&
                e.message.contains('inception down'),
          ),
        ),
      );
    });
  });
}
