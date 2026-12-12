import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/agent_models.dart';

/// Multi-provider support for Rose's TEXT brain only (typed commands,
/// background/delegated tasks, auto-memory, popup recovery).
///
/// Voice is NOT part of this: voice always runs on Gemini Live
/// (`gemini-4-live`) with the Gemini API key, exactly as before. Every
/// provider here is reached through an OpenAI-compatible
/// `POST {baseUrl}/chat/completions` endpoint with a Bearer key, which
/// is the same wire format the Inception Mercury client already used.
///
/// Anthropic has no preset on purpose: its direct API is not
/// OpenAI-compatible, so a preset would be a false promise. Claude
/// models can still be used through OpenRouter or a custom
/// OpenAI-compatible gateway base URL.
class TextProviderPreset {
  final String id;
  final String label;
  final String baseUrl;
  final String defaultModel;
  final List<String> suggestedModels;
  final String keyHint;
  final String note;

  const TextProviderPreset({
    required this.id,
    required this.label,
    required this.baseUrl,
    required this.defaultModel,
    required this.suggestedModels,
    required this.keyHint,
    required this.note,
  });
}

const List<TextProviderPreset> textProviderPresets = [
  TextProviderPreset(
    id: 'inception',
    label: 'Inception Mercury (default)',
    baseUrl: 'https://api.inceptionlabs.ai/v1',
    defaultModel: 'mercury-3',
    suggestedModels: AgentSettings.availableInceptionModels,
    keyHint: 'inc_...',
    note: 'Purana default text brain. Upar wali Inception key hi use hogi.',
  ),
  TextProviderPreset(
    id: 'gemini',
    label: 'Gemini (text)',
    baseUrl: 'https://generativelanguage.googleapis.com/v1beta/openai',
    defaultModel: 'gemini-2.5-flash',
    suggestedModels: ['gemini-2.5-flash', 'gemini-2.5-pro'],
    keyHint: 'AIza...',
    note:
        'Upar wali Gemini key hi use hogi. Ye text model hai — voice wala '
        'Gemini Live model alag rehta hai.',
  ),
  TextProviderPreset(
    id: 'openai',
    label: 'OpenAI',
    baseUrl: 'https://api.openai.com/v1',
    defaultModel: 'gpt-4o-mini',
    suggestedModels: ['gpt-4o-mini', 'gpt-4o'],
    keyHint: 'sk-...',
    note: 'Apni OpenAI API key daalein. Model naam badal sakte hain.',
  ),
  TextProviderPreset(
    id: 'openrouter',
    label: 'OpenRouter',
    baseUrl: 'https://openrouter.ai/api/v1',
    defaultModel: 'openai/gpt-4o-mini',
    suggestedModels: [
      'openai/gpt-4o-mini',
      'anthropic/claude-sonnet-4',
      'google/gemini-2.5-flash',
    ],
    keyHint: 'sk-or-...',
    note:
        'Ek key se kai models (Claude bhi, OpenRouter ke through). '
        'Model ID OpenRouter wala pura naam likhein.',
  ),
  TextProviderPreset(
    id: 'custom',
    label: 'Custom (OpenAI-compatible)',
    baseUrl: '',
    defaultModel: '',
    suggestedModels: [],
    keyHint: 'API key',
    note:
        'Koi bhi OpenAI-compatible endpoint: base URL (jaise '
        'https://example.com/v1), key aur model naam khud likhein.',
  ),
];

TextProviderPreset textProviderPresetById(String id) {
  for (final preset in textProviderPresets) {
    if (preset.id == id.trim()) return preset;
  }
  // Unknown/legacy id: fall back to the pre-existing default, never guess.
  return textProviderPresets.first;
}

/// A provider fully resolved against saved settings: which endpoint,
/// which key (never logged), which model.
class ResolvedTextProvider {
  final TextProviderPreset preset;
  final String baseUrl;
  final String apiKey;
  final String model;

  const ResolvedTextProvider({
    required this.preset,
    required this.baseUrl,
    required this.apiKey,
    required this.model,
  });

  String get id => preset.id;
  String get label => preset.label;
  String get displayName =>
      model.trim().isEmpty ? label : '$label · ${model.trim()}';

  bool get isConfigured => missingReason == null;

  /// Why this provider cannot run yet, or null when it can. Never
  /// contains the key itself.
  String? get missingReason {
    if (baseUrl.trim().isEmpty) {
      return '$label ke liye base URL Settings mein daalein.';
    }
    final uri = Uri.tryParse(baseUrl.trim());
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      return '$label ka base URL sahi nahi lag raha: ${baseUrl.trim()}';
    }
    if (apiKey.trim().isEmpty) {
      return '$label API key Settings mein add karein.';
    }
    if (model.trim().isEmpty) {
      return '$label ke liye model naam Settings mein likhein.';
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

  /// Accepts either a base URL (`.../v1`) or a pasted full endpoint
  /// (`.../v1/chat/completions`).
  Uri get chatUri {
    final base = _normalizedBase;
    if (base.endsWith('/chat/completions')) return Uri.parse(base);
    return Uri.parse('$base/chat/completions');
  }

  Uri get modelsUri {
    var base = _normalizedBase;
    if (base.endsWith('/chat/completions')) {
      base = base.substring(0, base.length - '/chat/completions'.length);
    }
    return Uri.parse('$base/models');
  }
}

String _keyForPreset(AgentSettings settings, String presetId) {
  return switch (presetId) {
    // Existing keys are reused, never duplicated into a second field.
    'inception' => settings.inceptionApiKey,
    'gemini' => settings.apiKey,
    'openai' => settings.openAiApiKey,
    'openrouter' => settings.openRouterApiKey,
    _ => settings.customProviderApiKey,
  };
}

/// Resolve the user's chosen text provider. With untouched settings
/// this is exactly the old behaviour: Inception Mercury, existing key,
/// existing Mercury model.
ResolvedTextProvider resolveTextProvider(AgentSettings settings) {
  final preset = textProviderPresetById(settings.textProviderId);
  final modelOverride = settings.textProviderModel.trim();
  final model = modelOverride.isNotEmpty
      ? modelOverride
      : preset.id == 'inception'
          ? (settings.inceptionModelId.trim().isEmpty
              ? preset.defaultModel
              : settings.inceptionModelId.trim())
          : preset.defaultModel;
  final baseOverride = settings.textProviderBaseUrl.trim();
  return ResolvedTextProvider(
    preset: preset,
    baseUrl: baseOverride.isNotEmpty ? baseOverride : preset.baseUrl,
    apiKey: _keyForPreset(settings, preset.id),
    model: model,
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
    final preset = textProviderPresetById('inception');
    return ResolvedTextProvider(
      preset: preset,
      baseUrl: preset.baseUrl,
      apiKey: settings.inceptionApiKey,
      model: settings.inceptionModelId.trim().isEmpty
          ? preset.defaultModel
          : settings.inceptionModelId.trim(),
    );
  }
  if (primary.id != 'gemini' && settings.apiKey.trim().isNotEmpty) {
    final preset = textProviderPresetById('gemini');
    return ResolvedTextProvider(
      preset: preset,
      baseUrl: preset.baseUrl,
      apiKey: settings.apiKey,
      model: preset.defaultModel,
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

Map<String, String> _authHeaders(ResolvedTextProvider provider) => {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer ${provider.apiKey.trim()}',
    };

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

/// Real, tiny connection test: one small chat completion against the
/// resolved provider. Reports pass/fail with the actual reason; the
/// key is never included in the result.
Future<TextConnectionResult> testTextProviderConnection(
  ResolvedTextProvider provider, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 20),
}) async {
  final missing = provider.missingReason;
  if (missing != null) {
    return TextConnectionResult(ok: false, message: missing);
  }
  final httpClient = client ?? http.Client();
  final ownsClient = client == null;
  try {
    final resp = await httpClient
        .post(
          provider.chatUri,
          headers: _authHeaders(provider),
          body: jsonEncode({
            'model': provider.model.trim(),
            'messages': [
              {'role': 'user', 'content': 'Reply with exactly: OK'},
            ],
            'max_tokens': 8,
          }),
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
            '${provider.label} ne jawab diya par wo OpenAI-compatible '
            'JSON nahi tha.',
      );
    }
    if (extractChatContent(decoded).isEmpty &&
        ((decoded['choices'] as List?)?.isEmpty ?? true)) {
      return TextConnectionResult(
        ok: false,
        message:
            '${provider.label} ne khaali jawab diya (koi choice nahi) — '
            'model naam check karein: ${provider.model.trim()}',
      );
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
          'network ya base URL check karein.',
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

/// List model ids from the provider's OpenAI-compatible `/models`.
Future<List<String>> fetchTextProviderModels(
  ResolvedTextProvider provider, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final missing = provider.missingReason;
  // Model name itself is not needed to list models.
  if (missing != null && provider.model.trim().isNotEmpty) {
    throw TextProviderException(missing);
  }
  if (provider.baseUrl.trim().isEmpty || provider.apiKey.trim().isEmpty) {
    throw TextProviderException(
      missing ?? '${provider.label} base URL / API key pehle daalein.',
    );
  }
  final httpClient = client ?? http.Client();
  final ownsClient = client == null;
  try {
    final resp = await httpClient
        .get(provider.modelsUri, headers: _authHeaders(provider))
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
      if (ids.length >= 200) break;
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
