import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/agent_models.dart';

/// Multi-provider support for Rose's TEXT brain only (typed commands,
/// background/delegated tasks, auto-memory, popup recovery).
///
/// X's final preset list (12 Dec 2026) is exactly five providers —
/// Google Gemini, NVIDIA NIM, OpenRouter, Cloudflare Workers AI,
/// Z.ai — plus one Custom provider where the user sets base URL + key +
/// model and picks the wire format (OpenAI / Anthropic / Gemini).
/// Nothing else is offered as a preset.
///
/// The pre-existing Inception Mercury setup is NOT a preset anymore,
/// but it is preserved as the legacy default: untouched settings keep
/// running on Mercury with the existing key/model, and Mercury (then
/// Gemini text) is the fallback when a chosen provider fails before
/// any tool ran. Existing Gemini/Inception/Tavily keys are reused
/// as-is; new keys join the Android Keystore secret set.
///
/// Voice is separate: Gemini Live by default, OpenAI Realtime as a
/// clearly-labelled testing option (see openai_realtime_client.dart).
enum TextWireFormat { openai, anthropic, gemini }

TextWireFormat textWireFormatFromName(String name) {
  return switch (name.trim().toLowerCase()) {
    'anthropic' => TextWireFormat.anthropic,
    'gemini' => TextWireFormat.gemini,
    _ => TextWireFormat.openai,
  };
}

extension TextWireFormatLabel on TextWireFormat {
  String get id => name;
  String get label => switch (this) {
    TextWireFormat.openai => 'OpenAI format',
    TextWireFormat.anthropic => 'Anthropic format',
    TextWireFormat.gemini => 'Gemini format',
  };

  /// Honest tool-calling note shown in Settings for Custom.
  String get toolNote => switch (this) {
    TextWireFormat.openai =>
      'Tool-calling: OpenAI function tools map hote hain (endpoint '
          'support kare to phone tools chalenge).',
    TextWireFormat.anthropic =>
      'Tool-calling: Anthropic tool_use/tool_result map hota hai '
          '(endpoint support kare to phone tools chalenge).',
    TextWireFormat.gemini =>
      'Tool-calling: Gemini functionDeclarations/functionCall map '
          'hota hai (endpoint support kare to phone tools chalenge).',
  };
}

class TextProviderPreset {
  final String id;
  final String label;
  final String baseUrl;
  final String defaultModel;
  final List<String> suggestedModels;
  final String keyHint;
  final String note;

  /// One-line free-tier limit shown in Settings (verified 12 Dec 2026).
  final String freeLimit;

  /// Where the user gets a key.
  final String keyUrl;

  final TextWireFormat format;

  const TextProviderPreset({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.defaultModel,
    required this.suggestedModels,
    required this.keyHint,
    required this.note,
    this.freeLimit = '',
    this.keyUrl = '',
    this.format = TextWireFormat.openai,
  });
}

/// The five presets X approved. Order is the Settings order.
const List<TextProviderPreset> textProviderPresets = [
  TextProviderPreset(
    id: 'gemini',
    label: 'Google Gemini',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    defaultModel: 'gemini-2.5-flash',
    suggestedModels: ['gemini-2.5-flash-lite', 'gemini-2.5-flash'],
    keyHint: 'AIza...',
    note:
        'Upar wali Gemini key hi use hogi. Ye text model hai — voice wala '
        'Gemini Live model alag rehta hai.',
    freeLimit:
        'Free: Flash-Lite ~500 req/day, Gemma 4 ~14,400/day, main Flash '
        '~20/day.',
    keyUrl: 'https://aistudio.google.com/apikey',
  ),
  TextProviderPreset(
    id: 'nvidia',
    label: 'NVIDIA NIM',
    baseUrl: 'https://integrate.api.nvidia.com/v1',
    // Exact model IDs come from "Fetch models" with the user's key;
    // guessing an ID here would be a false promise.
    defaultModel: '',
    suggestedModels: [],
    keyHint: 'nvapi-...',
    note:
        'Models: Nemotron 3 Ultra, GLM 5.3 Flash, Kimi K3.1 Pro, '
        'DeepSeek V4 — key daal kar "Fetch models" se exact model ID '
        'chuno, ya khud likho. Sach ye hai: speed kabhi slow ho sakti '
        'hai; timeout par Rose purane default par gir jayegi aur bata '
        'degi.',
    freeLimit: 'Free: ~40 req/min, daily cap published nahi hai.',
    keyUrl: 'https://build.nvidia.com',
  ),
  TextProviderPreset(
    id: 'openrouter',
    label: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultModel: 'openrouter/free',
    suggestedModels: [
      'openrouter/free',
      'openai/gpt-4o-mini',
      'anthropic/claude-sonnet-4',
      'google/gemini-2.5-flash',
    ],
    keyHint: 'sk-or-...',
    note:
        'Ek key se kai models. Free ke liye ":free" wala model ID chuno '
        '("Fetch models" se list milegi) ya openrouter/free rakho.',
    freeLimit:
        'Free: ":free" models 50 req/day (ek baar \$10 credits par '
        '1,000/day).',
    keyUrl: 'https://openrouter.ai/keys',
  ),
  TextProviderPreset(
    id: 'cloudflare',
    label: 'Cloudflare Workers AI',
    baseUrl: 'https://api.cloudflare.com/client/v4/accounts/{account_id}/ai/v1',
    defaultModel: '',
    suggestedModels: [],
    keyHint: 'Cloudflare API token',
    note:
        'URL me tumhara apna account_id chahiye: dash.cloudflare.com '
        'kholo, apna account chuno — account_id dashboard URL / account '
        'home par dikhta hai, wahi neeche wale field me daalo. Phir API '
        'token daal kar "Fetch models" se model chuno ya khud likho '
        '(model ID @cf/... se shuru hota hai).',
    freeLimit: 'Free: 10,000 Neurons/day.',
    keyUrl: 'https://dash.cloudflare.com',
  ),
  TextProviderPreset(
    id: 'zai',
    label: 'Z.ai',
    baseUrl: 'https://api.z.ai/api/paas/v4',
    defaultModel: 'glm-4.7-flash',
    suggestedModels: ['glm-4.7-flash', 'glm-4.5-flash', 'glm-4.6v-flash'],
    keyHint: 'Z.ai API key',
    note:
        'GLM Flash models free hain aur bina card ke kaam karte hain '
        '(X ne khud test kiya). Ek time par sirf 1 request chalti hai '
        '(GLM-4.5-Flash par 2); lambi baat-cheet (8K+ tokens) par '
        'speed throttle ho sakti hai.',
    freeLimit:
        'Free: GLM-4.7/4.5/4.6V-Flash, ek time par 1 request '
        '(4.5-Flash par 2), 8K+ par throttle.',
    keyUrl: 'https://z.ai',
  ),
];

/// Custom provider card (not one of the five presets): user sets base
/// URL + key + model + wire format.
const TextProviderPreset customTextProviderPreset = TextProviderPreset(
  id: 'custom',
  label: 'Custom provider',
  baseUrl: '',
  defaultModel: '',
  suggestedModels: [],
  keyHint: 'API key',
  note:
      'Apna endpoint khud set karo: format chuno, base URL, key aur '
      'model naam likho.',
);

/// Legacy default, preserved but not offered as a preset.
const TextProviderPreset legacyMercuryPreset = TextProviderPreset(
  id: 'inception',
  label: 'Inception Mercury (purana default)',
  baseUrl: 'https://api.inceptionlabs.ai/v1',
  defaultModel: 'mercury-3',
  suggestedModels: AgentSettings.availableInceptionModels,
  keyHint: 'inc_...',
  note: 'Purana default text brain. Upar wali Inception key hi use hogi.',
);

TextProviderPreset textProviderPresetById(String id) {
  final clean = id.trim();
  if (clean == 'custom') return customTextProviderPreset;
  for (final preset in textProviderPresets) {
    if (preset.id == clean) return preset;
  }
  // 'inception' and any unknown/legacy id: the pre-existing default.
  return legacyMercuryPreset;
}

/// A provider fully resolved against saved settings: which endpoint,
/// which key (never logged), which model, which wire format.
class ResolvedTextProvider {
  final TextProviderPreset preset;
  final String baseUrl;
  final String apiKey;
  final String model;
  final TextWireFormat format;

  const ResolvedTextProvider({
    required this.preset,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
    this.format = TextWireFormat.openai,
  });

  String get id => preset.id;
  String get label => preset.label;
  String get displayName =>
      model.trim().isEmpty ? label : '$label · ${model.trim()}';

  bool get isConfigured => missingReason == null;

  /// Why this provider cannot run yet, or null when it can. Never
  /// contains the key itself.
  String? get missingReason {
    final base = baseUrl.trim();
    if (base.isEmpty) {
      return '$label ke liye base URL Settings mein daalein.';
    }
    if (base.contains('{account_id}')) {
      return '$label ke liye apna Cloudflare account_id Settings mein '
          'daalein (dash.cloudflare.com par account home me dikhta hai).';
    }
    if (base.contains(' ') || base.contains('\n')) {
      return '$label ka base URL sahi nahi hai (beech me space hai): $base';
    }
    final uri = Uri.tryParse(base);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return '$label ka base URL sahi nahi lag raha: $base — '
          'https:// se shuru hone wala pura URL likhein, jaise '
          'https://example.com/v1';
    }
    if (apiKey.trim().isEmpty) {
      return '$label API key Settings mein add karein.';
    }
    if (model.trim().isEmpty) {
      return '$label ke liye model naam Settings mein likhein ya '
          '"Fetch models" se chunein.';
    }
    return null;
  }

  String get _normalizedBase {
    var base = baseUrl.trim();
    while (base.endsWith('/')) {
      base = base.substring(0, base.length - 1);
    }
    return base;
  }

  /// Chat endpoint for this provider's wire format. Accepts either a
  /// base URL or a pasted full endpoint.
  Uri get chatUri {
    final base = _normalizedBase;
    return switch (format) {
      TextWireFormat.openai => Uri.parse(
        base.endsWith('/chat/completions') ? base : '$base/chat/completions',
      ),
      TextWireFormat.anthropic => Uri.parse(
        base.endsWith('/messages')
            ? base
            : base.endsWith('/v1')
            ? '$base/messages'
            : '$base/v1/messages',
      ),
      TextWireFormat.gemini => _geminiUri(base),
    };
  }

  Uri _geminiUri(String base) {
    if (base.contains(':generateContent')) return Uri.parse(base);
    var modelId = model.trim();
    if (modelId.startsWith('models/')) {
      modelId = modelId.substring('models/'.length);
    }
    if (base.endsWith('/models')) {
      return Uri.parse('$base/$modelId:generateContent');
    }
    return Uri.parse('$base/models/$modelId:generateContent');
  }

  /// Model-list endpoint. Only the OpenAI format has a standard one;
  /// Anthropic/Gemini-format custom endpoints do not, so callers must
  /// say so honestly instead of guessing a URL.
  Uri? get modelsUri {
    if (format != TextWireFormat.openai) return null;
    var base = _normalizedBase;
    if (base.endsWith('/chat/completions')) {
      base = base.substring(0, base.length - '/chat/completions'.length);
    }
    return Uri.parse('$base/models');
  }

  /// Auth headers per format. Gemini native auth is the
  /// `x-goog-api-key` header (current official way; Bearer is for the
  /// OpenAI-compatible endpoint only and 401s on :generateContent).
  Map<String, String> get authHeaders {
    final key = apiKey.trim();
    return switch (format) {
      TextWireFormat.openai => {
        'Content-Type': 'application/json',
        'Authorization': 'Bearer $key',
      },
      TextWireFormat.anthropic => {
        'Content-Type': 'application/json',
        'x-api-key': key,
        'anthropic-version': '2023-06-01',
      },
      TextWireFormat.gemini => {
        'Content-Type': 'application/json',
        'x-goog-api-key': key,
      },
    };
  }
}

String _keyForPreset(AgentSettings settings, String presetId) {
  return switch (presetId) {
    // Existing keys are reused, never duplicated into a second field.
    'inception' => settings.inceptionApiKey,
    'gemini' => settings.apiKey,
    'nvidia' => settings.nvidiaApiKey,
    'openrouter' => settings.openRouterApiKey,
    'cloudflare' => settings.cloudflareApiKey,
    'zai' => settings.zAiApiKey,
    _ => settings.customProviderApiKey,
  };
}

/// Resolve the user's chosen text provider. With untouched settings
/// this is exactly the old behaviour: Inception Mercury, existing key,
/// existing Mercury model.
ResolvedTextProvider resolveTextProvider(AgentSettings settings) {
  final preset = textProviderPresetById(settings.textProviderId);
  if (preset.id == 'custom') {
    return ResolvedTextProvider(
      preset: preset,
      baseUrl: settings.customProviderBaseUrl.trim().isNotEmpty
          ? settings.customProviderBaseUrl.trim()
          : settings.textProviderBaseUrl.trim(),
      apiKey: settings.customProviderApiKey,
      model: settings.customProviderModel.trim().isNotEmpty
          ? settings.customProviderModel.trim()
          : settings.textProviderModel.trim(),
      format: textWireFormatFromName(settings.customProviderFormat),
    );
  }
  final perPresetModel = (settings.textProviderModels[preset.id] ?? '').trim();
  // Legacy single model field only applies when it was saved for this
  // same provider choice (pre per-preset saves).
  final legacyModel =
      settings.textProviderId.trim() == preset.id &&
          settings.textProviderModels.isEmpty
      ? settings.textProviderModel.trim()
      : '';
  final model = perPresetModel.isNotEmpty
      ? perPresetModel
      : legacyModel.isNotEmpty
      ? legacyModel
      : preset.id == 'inception'
      ? (settings.inceptionModelId.trim().isEmpty
            ? preset.defaultModel
            : settings.inceptionModelId.trim())
      : preset.defaultModel;
  var baseUrl = preset.baseUrl;
  if (preset.id == 'cloudflare') {
    final accountId = settings.cloudflareAccountId.trim();
    if (accountId.isNotEmpty) {
      baseUrl = baseUrl.replaceAll(
        '{account_id}',
        Uri.encodeComponent(accountId),
      );
    }
  }
  return ResolvedTextProvider(
    preset: preset,
    baseUrl: baseUrl,
    apiKey: _keyForPreset(settings, preset.id),
    model: model,
    format: preset.format,
  );
}

/// The old default to fall back to when a *chosen* (non-default)
/// provider fails before doing any work: Inception Mercury first (if
/// still enabled and keyed), then Gemini text with the existing key.
/// Returns null when the chosen provider already is the default, or
/// when no fallback is configured — then the failure is reported
/// honestly instead of silently switching brains.
ResolvedTextProvider? resolveFallbackTextProvider(AgentSettings settings) {
  final primary = resolveTextProvider(settings);
  if (primary.id == 'inception') return null;

  if (settings.useInceptionForNonVoice &&
      settings.inceptionApiKey.trim().isNotEmpty) {
    return ResolvedTextProvider(
      preset: legacyMercuryPreset,
      baseUrl: legacyMercuryPreset.baseUrl,
      apiKey: settings.inceptionApiKey,
      model: settings.inceptionModelId.trim().isEmpty
          ? legacyMercuryPreset.defaultModel
          : settings.inceptionModelId.trim(),
    );
  }
  if (primary.id != 'gemini' && settings.apiKey.trim().isNotEmpty) {
    final preset = textProviderPresetById('gemini');
    final savedModel = (settings.textProviderModels['gemini'] ?? '').trim();
    return ResolvedTextProvider(
      preset: preset,
      baseUrl: preset.baseUrl,
      apiKey: settings.apiKey,
      model: savedModel.isNotEmpty ? savedModel : preset.defaultModel,
    );
  }
  return null;
}

/// Strip anything that could echo the key back, collapse whitespace and
/// cap length, so provider error bodies are safe to show/log.
String sanitizeProviderError(String raw, {String apiKey = ''}) {
  var text = raw;
  final key = apiKey.trim();
  if (key.isNotEmpty) text = text.replaceAll(key, '[key hidden]');
  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length > 300) text = '${text.substring(0, 300)}…';
  return text;
}

/// A text-provider failure. [toolCallsExecuted] is the fallback safety
/// gate: once a tool has actually run on the phone, retrying the whole
/// task on another provider could repeat a real action (e.g. send a
/// message twice), so fallback is only allowed when this is 0.
class TextProviderException implements Exception {
  final String message;
  final int? statusCode;
  final int toolCallsExecuted;

  const TextProviderException(
    this.message, {
    this.statusCode,
    this.toolCallsExecuted = 0,
  });

  bool get canFallBack => toolCallsExecuted == 0;

  @override
  String toString() => message;
}

class TextConnectionResult {
  final bool ok;
  final String message;

  const TextConnectionResult({required this.ok, required this.message});
}

/// One tool call in canonical form, whatever the wire format was.
class ParsedToolCall {
  final String id;
  final String name;
  final Map<String, dynamic> args;

  const ParsedToolCall({
    required this.id,
    required this.name,
    required this.args,
  });
}

class ParsedChatReply {
  final String text;
  final List<ParsedToolCall> toolCalls;

  const ParsedChatReply({required this.text, required this.toolCalls});

  bool get isEmpty => text.trim().isEmpty && toolCalls.isEmpty;
}

/// Extract assistant text from an OpenAI-compatible chat response.
/// Content may be a plain string or a list of text parts.
String extractChatContent(Map<String, dynamic> decoded) {
  final choices = decoded['choices'];
  if (choices is! List || choices.isEmpty) return '';
  final first = choices.first;
  if (first is! Map) return '';
  final message = first['message'];
  if (message is! Map) return '';
  final content = message['content'];
  if (content is String) return content.trim();
  if (content is List) {
    final parts = <String>[];
    for (final part in content) {
      if (part is Map && part['text'] != null) {
        parts.add(part['text'].toString());
      } else if (part is String) {
        parts.add(part);
      }
    }
    return parts.join().trim();
  }
  return '';
}

Map<String, dynamic> _asStringMap(dynamic raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};

/// Parse a chat reply in any of the three wire formats into canonical
/// text + tool calls. Throws [TextProviderException] with an honest
/// message when the body is not the format it claims to be.
ParsedChatReply parseChatReply(
  TextWireFormat format,
  Map<String, dynamic> decoded, {
  required String providerLabel,
  required String model,
}) {
  return switch (format) {
    TextWireFormat.openai => _parseOpenAiReply(decoded, providerLabel, model),
    TextWireFormat.anthropic => _parseAnthropicReply(
      decoded,
      providerLabel,
      model,
    ),
    TextWireFormat.gemini => _parseGeminiReply(decoded, providerLabel, model),
  };
}

ParsedChatReply _parseOpenAiReply(
  Map<String, dynamic> decoded,
  String label,
  String model,
) {
  final choices = decoded['choices'];
  if (choices is! List || choices.isEmpty || choices.first is! Map) {
    throw TextProviderException(
      '$label se khaali jawab aaya (koi choice nahi) — model naam '
      'check karein: $model',
    );
  }
  final message = (choices.first as Map)['message'];
  if (message is! Map) {
    throw TextProviderException('$label ke jawab me message nahi tha.');
  }
  final toolCalls = <ParsedToolCall>[];
  final rawCalls = message['tool_calls'];
  if (rawCalls is List) {
    for (final raw in rawCalls) {
      if (raw is! Map) continue;
      final fn = _asStringMap(raw['function']);
      final name = (fn['name'] ?? '').toString();
      if (name.isEmpty) continue;
      var args = <String, dynamic>{};
      final rawArgs = fn['arguments'];
      if (rawArgs is String && rawArgs.trim().isNotEmpty) {
        try {
          final parsed = jsonDecode(rawArgs);
          if (parsed is Map) args = Map<String, dynamic>.from(parsed);
        } catch (_) {}
      } else if (rawArgs is Map) {
        args = Map<String, dynamic>.from(rawArgs);
      }
      toolCalls.add(
        ParsedToolCall(
          id: (raw['id'] ?? '').toString(),
          name: name,
          args: args,
        ),
      );
    }
  }
  return ParsedChatReply(
    text: extractChatContent(decoded),
    toolCalls: toolCalls,
  );
}

ParsedChatReply _parseAnthropicReply(
  Map<String, dynamic> decoded,
  String label,
  String model,
) {
  final content = decoded['content'];
  if (content is! List) {
    throw TextProviderException(
      '$label ka jawab Anthropic format me nahi tha (content list '
      'nahi mili) — base URL/format check karein, model: $model',
    );
  }
  final texts = <String>[];
  final toolCalls = <ParsedToolCall>[];
  for (final block in content) {
    if (block is! Map) continue;
    if (block['type'] == 'text' && block['text'] != null) {
      texts.add(block['text'].toString());
    } else if (block['type'] == 'tool_use') {
      final name = (block['name'] ?? '').toString();
      if (name.isEmpty) continue;
      toolCalls.add(
        ParsedToolCall(
          id: (block['id'] ?? '').toString(),
          name: name,
          args: _asStringMap(block['input']),
        ),
      );
    }
  }
  return ParsedChatReply(text: texts.join().trim(), toolCalls: toolCalls);
}

ParsedChatReply _parseGeminiReply(
  Map<String, dynamic> decoded,
  String label,
  String model,
) {
  final candidates = decoded['candidates'];
  if (candidates is! List || candidates.isEmpty || candidates.first is! Map) {
    final blockReason = _asStringMap(
      decoded['promptFeedback'],
    )['blockReason']?.toString();
    throw TextProviderException(
      blockReason != null && blockReason.isNotEmpty
          ? '$label ne jawab block kiya ($blockReason) — model: $model'
          : '$label se khaali jawab aaya (koi candidate nahi) — model '
                'naam check karein: $model',
    );
  }
  final parts = _asStringMap((candidates.first as Map)['content'])['parts'];
  final texts = <String>[];
  final toolCalls = <ParsedToolCall>[];
  if (parts is List) {
    for (final part in parts) {
      if (part is! Map) continue;
      if (part['text'] != null) texts.add(part['text'].toString());
      final call = part['functionCall'];
      if (call is Map) {
        final name = (call['name'] ?? '').toString();
        if (name.isEmpty) continue;
        toolCalls.add(
          ParsedToolCall(
            // Gemini function calls carry no id; the name is the key the
            // functionResponse must echo back.
            id: name,
            name: name,
            args: _asStringMap(call['args']),
          ),
        );
      }
    }
  }
  return ParsedChatReply(text: texts.join().trim(), toolCalls: toolCalls);
}

/// Real, tiny connection test: one small chat request against the
/// resolved provider, in its own wire format. Reports pass/fail with
/// the actual reason; the key is never included in the result.
Future<TextConnectionResult> testTextProviderConnection(
  ResolvedTextProvider provider, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final missing = provider.missingReason;
  if (missing != null) {
    return TextConnectionResult(ok: false, message: missing);
  }
  final httpClient = client ?? http.Client();
  final ownsClient = client == null;
  try {
    final body = switch (provider.format) {
      TextWireFormat.openai => {
        'model': provider.model.trim(),
        'messages': [
          {'role': 'user', 'content': 'Reply with exactly: OK'},
        ],
        'max_tokens': 8,
      },
      TextWireFormat.anthropic => {
        'model': provider.model.trim(),
        'max_tokens': 8,
        'messages': [
          {'role': 'user', 'content': 'Reply with exactly: OK'},
        ],
      },
      TextWireFormat.gemini => {
        'contents': [
          {
            'role': 'user',
            'parts': [
              {'text': 'Reply with exactly: OK'},
            ],
          },
        ],
        'generationConfig': {'maxOutputTokens': 8},
      },
    };
    final resp = await httpClient
        .post(
          provider.chatUri,
          headers: provider.authHeaders,
          body: jsonEncode(body),
        )
        .timeout(timeout);
    if (resp.statusCode != 200) {
      return TextConnectionResult(
        ok: false,
        message:
            '${provider.label} test fail (HTTP ${resp.statusCode}): '
            '${sanitizeProviderError(resp.body, apiKey: provider.apiKey)}',
      );
    }
    Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    } catch (_) {
      return TextConnectionResult(
        ok: false,
        message:
            '${provider.label} ne jawab diya par wo ${provider.format.label} '
            'JSON nahi tha.',
      );
    }
    try {
      final reply = parseChatReply(
        provider.format,
        decoded,
        providerLabel: provider.label,
        model: provider.model.trim(),
      );
      if (reply.isEmpty) {
        return TextConnectionResult(
          ok: false,
          message:
              '${provider.label} ne khaali jawab diya — model naam check '
              'karein: ${provider.model.trim()}',
        );
      }
    } on TextProviderException catch (e) {
      return TextConnectionResult(ok: false, message: e.message);
    }
    return TextConnectionResult(
      ok: true,
      message:
          'Connection OK — ${provider.displayName} ne asal request ka '
          'jawab diya.',
    );
  } on TimeoutException {
    return TextConnectionResult(
      ok: false,
      message:
          '${provider.label} test timeout (${timeout.inSeconds}s) — '
          'network, base URL ya slow provider; dobara try karein.',
    );
  } catch (e) {
    return TextConnectionResult(
      ok: false,
      message:
          '${provider.label} test fail: '
          '${sanitizeProviderError(e.toString(), apiKey: provider.apiKey)}',
    );
  } finally {
    if (ownsClient) httpClient.close();
  }
}

/// List model ids from an OpenAI-format provider's `/models`.
/// Anthropic/Gemini-format custom endpoints have no standard list
/// endpoint, so this fails honestly instead of guessing.
Future<List<String>> fetchTextProviderModels(
  ResolvedTextProvider provider, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final modelsUri = provider.modelsUri;
  if (modelsUri == null) {
    throw TextProviderException(
      '${provider.format.label} me model list fetch support nahi hai — '
      'model naam khud likhein.',
    );
  }
  if (provider.baseUrl.trim().isEmpty ||
      provider.baseUrl.contains('{account_id}') ||
      provider.apiKey.trim().isEmpty) {
    throw TextProviderException(
      provider.missingReason ??
          '${provider.label} base URL / API key pehle daalein.',
    );
  }
  final httpClient = client ?? http.Client();
  final ownsClient = client == null;
  try {
    final resp = await httpClient
        .get(modelsUri, headers: provider.authHeaders)
        .timeout(timeout);
    if (resp.statusCode != 200) {
      throw TextProviderException(
        '${provider.label} models fetch fail (HTTP ${resp.statusCode}): '
        '${sanitizeProviderError(resp.body, apiKey: provider.apiKey)}',
        statusCode: resp.statusCode,
      );
    }
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    final list = (decoded['data'] as List?) ?? const [];
    final ids = <String>[];
    for (final item in list) {
      if (item is Map && item['id'] != null) {
        final id = item['id'].toString().trim();
        if (id.isNotEmpty && !ids.contains(id)) ids.add(id);
      }
      if (ids.length >= 300) break;
    }
    return ids;
  } on TextProviderException {
    rethrow;
  } catch (e) {
    throw TextProviderException(
      '${provider.label} models fetch fail: '
      '${sanitizeProviderError(e.toString(), apiKey: provider.apiKey)}',
    );
  } finally {
    if (ownsClient) httpClient.close();
  }
}
