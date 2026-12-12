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
  group('provider resolution / backward compat', () {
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
      final settings = AgentSettings.fromJsonString(jsonEncode({
        'apiKey': 'gem_old',
        'modelId': 'gemini-4-live',
        'inceptionApiKey': 'inc_old',
        'inceptionModelId': 'mercury-2.5',
        'tavilyApiKey': 'tv_old',
      }));
      expect(settings.textProviderId, 'inception');
      expect(settings.apiKey, 'gem_old');
      expect(settings.tavilyApiKey, 'tv_old');
      final provider = resolveTextProvider(settings);
      expect(provider.model, 'mercury-2.5');
      expect(provider.apiKey, 'inc_old');
    });

    test('gemini preset reuses Gemini key, text model is not Live model',
        () {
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

    test('openai/openrouter/custom keys stay separate', () {
      const base = AgentSettings(
        openAiApiKey: 'sk-openai',
        openRouterApiKey: 'sk-or',
        customProviderApiKey: 'custom-key',
        textProviderBaseUrl: 'https://example.com/v1/',
        textProviderModel: 'some-model',
      );
      expect(
        resolveTextProvider(base.copyWith(textProviderId: 'openai')).apiKey,
        'sk-openai',
      );
      expect(
        resolveTextProvider(base.copyWith(textProviderId: 'openrouter'))
            .apiKey,
        'sk-or',
      );
      final custom =
          resolveTextProvider(base.copyWith(textProviderId: 'custom'));
      expect(custom.apiKey, 'custom-key');
      expect(
        custom.chatUri.toString(),
        'https://example.com/v1/chat/completions',
      );
      expect(custom.modelsUri.toString(), 'https://example.com/v1/models');
    });

    test('custom full chat endpoint pasted as base URL still works', () {
      const settings = AgentSettings(
        textProviderId: 'custom',
        textProviderBaseUrl: 'https://example.com/v1/chat/completions',
        textProviderModel: 'm',
        customProviderApiKey: 'k',
      );
      final provider = resolveTextProvider(settings);
      expect(
        provider.chatUri.toString(),
        'https://example.com/v1/chat/completions',
      );
      expect(provider.modelsUri.toString(), 'https://example.com/v1/models');
    });

    test('unknown provider id falls back to inception preset', () {
      const settings = AgentSettings(textProviderId: 'nope');
      expect(resolveTextProvider(settings).id, 'inception');
    });

    test('no Anthropic preset (direct API is not OpenAI-compatible)', () {
      expect(
        textProviderPresets.map((p) => p.id),
        ['inception', 'gemini', 'openai', 'openrouter', 'custom'],
      );
    });

    test('new keys are Keystore secrets and blank in public JSON', () {
      const settings = AgentSettings(
        openAiApiKey: 'sk-openai',
        openRouterApiKey: 'sk-or',
        customProviderApiKey: 'custom-key',
      );
      expect(
        AgentSettings.secretKeys,
        containsAll(
            ['openAiApiKey', 'openRouterApiKey', 'customProviderApiKey']),
      );
      final public = settings.toPublicJson();
      expect(public['openAiApiKey'], '');
      expect(public['openRouterApiKey'], '');
      expect(public['customProviderApiKey'], '');
      final restored =
          const AgentSettings().withSecrets(settings.extractSecrets());
      expect(restored.openAiApiKey, 'sk-openai');
      expect(restored.openRouterApiKey, 'sk-or');
      expect(restored.customProviderApiKey, 'custom-key');
    });

    test('fallback is Mercury first, then Gemini text', () {
      const withBoth = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-openai',
        inceptionApiKey: 'inc_key',
        apiKey: 'gem_key',
      );
      expect(resolveFallbackTextProvider(withBoth)?.id, 'inception');

      final mercuryOff = withBoth.copyWith(useInceptionForNonVoice: false);
      expect(resolveFallbackTextProvider(mercuryOff)?.id, 'gemini');

      const none = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-openai',
      );
      expect(resolveFallbackTextProvider(none), isNull);
    });
  });

  group('test connection (mock HTTP)', () {
    test('pass sends small real request with bearer key and model',
        () async {
      late http.Request seen;
      final client = MockClient((request) async {
        seen = request;
        return http.Response(chatReply('OK'), 200);
      });
      const settings = AgentSettings(
        textProviderId: 'openrouter',
        openRouterApiKey: 'sk-or-secret',
        textProviderModel: 'anthropic/claude-sonnet-4',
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

    test('fail reports status and reason, key sanitized out', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'error': {'message': 'bad key sk-openai-secret rejected'},
          }),
          401,
        );
      });
      const settings = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-openai-secret',
      );
      final result = await testTextProviderConnection(
        resolveTextProvider(settings),
        client: client,
      );
      expect(result.ok, isFalse);
      expect(result.message, contains('401'));
      expect(result.message, contains('[key hidden]'));
      expect(result.message, isNot(contains('sk-openai-secret')));
    });

    test('missing key fails without any request', () async {
      var called = false;
      final client = MockClient((request) async {
        called = true;
        return http.Response(chatReply('OK'), 200);
      });
      const settings = AgentSettings(textProviderId: 'openai');
      final result = await testTextProviderConnection(
        resolveTextProvider(settings),
        client: client,
      );
      expect(result.ok, isFalse);
      expect(called, isFalse);
    });

    test('fetch models parses ids', () async {
      final client = MockClient((request) async {
        expect(request.url.toString(), 'https://api.openai.com/v1/models');
        return http.Response(
          jsonEncode({
            'data': [
              {'id': 'gpt-4o-mini'},
              {'id': 'gpt-4o'},
              {'id': 'gpt-4o'},
            ],
          }),
          200,
        );
      });
      const settings = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-test',
      );
      final models = await fetchTextProviderModels(
        resolveTextProvider(settings),
        client: client,
      );
      expect(models, ['gpt-4o-mini', 'gpt-4o']);
    });
  });

  group('client routing + fallback (mock HTTP)', () {
    test('routes to chosen provider, tool loop runs, no Mercury knob',
        () async {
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
        textProviderId: 'openai',
        openAiApiKey: 'sk-test',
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
      expect(
        requests.first.url.toString(),
        'https://api.openai.com/v1/chat/completions',
      );
      final body =
          jsonDecode(requests.first.body) as Map<String, dynamic>;
      expect(body['model'], 'gpt-4o-mini');
      expect(body.containsKey('reasoning_effort'), isFalse);
      expect(body.containsKey('tools'), isTrue);
    });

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

    test('primary fails before tools -> fallback runs, user notified',
        () async {
      const settings = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-test',
        inceptionApiKey: 'inc_test',
      );
      final notices = <String>[];
      final reply = await runTextBrainWithFallback(
        primary: resolveTextProvider(settings),
        fallback: resolveFallbackTextProvider(settings),
        attempt: (provider) async {
          if (provider.id == 'openai') {
            throw const TextProviderException('OpenAI API 500: boom',
                statusCode: 500);
          }
          return 'Mercury se jawab';
        },
        onFallback: (from, to, reason) =>
            notices.add('${from.id}->${to.id}: $reason'),
      );
      expect(reply, 'Mercury se jawab');
      expect(notices, ['openai->inception: OpenAI API 500: boom']);
    });

    test('failure after a tool ran -> NO fallback (no repeated action)',
        () async {
      const settings = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-test',
        inceptionApiKey: 'inc_test',
      );
      var fallbackRan = false;
      await expectLater(
        runTextBrainWithFallback(
          primary: resolveTextProvider(settings),
          fallback: resolveFallbackTextProvider(settings),
          attempt: (provider) async {
            if (provider.id == 'openai') {
              throw const TextProviderException('mid-task fail',
                  toolCallsExecuted: 1);
            }
            fallbackRan = true;
            return 'should not happen';
          },
        ),
        throwsA(isA<TextProviderException>()),
      );
      expect(fallbackRan, isFalse);
    });

    test('fallback also fails -> both reasons reported', () async {
      const settings = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-test',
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
                e.message.contains('openai down') &&
                e.message.contains('inception down'),
          ),
        ),
      );
    });

    test('empty model reply is an honest failure, not "Done."', () async {
      final client = MockClient(
        (request) async => http.Response(chatReply(''), 200),
      );
      const settings = AgentSettings(
        textProviderId: 'openai',
        openAiApiKey: 'sk-test',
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
}
