import '../models/agent_models.dart';
import 'text_brain_client.dart';
import 'text_provider.dart';

typedef InceptionToolRunner = TextToolRunner;

/// Back-compat wrapper: Inception Mercury is now one preset of the
/// generic OpenAI-compatible text brain (see text_provider.dart /
/// text_brain_client.dart). Existing callers and tests keep working;
/// new code should resolve a provider and use [TextBrainClient].
class InceptionClient {
  final TextBrainClient _client;

  InceptionClient({TextBrainClient? client})
      : _client = client ?? TextBrainClient();

  static Future<List<String>> fetchModels(String apiKey) async {
    final key = apiKey.trim();
    if (key.isEmpty) return AgentSettings.availableInceptionModels;
    final preset = textProviderPresetById('inception');
    final ids = await fetchTextProviderModels(
      ResolvedTextProvider(
        preset: preset,
        baseUrl: preset.baseUrl,
        apiKey: key,
        model: preset.defaultModel,
      ),
    );
    return ids.isEmpty ? AgentSettings.availableInceptionModels : ids;
  }

  static List<Map<String, dynamic>> convertToolsToOpenAi(
    List<Map<String, dynamic>> declarations, {
    Set<String>? allowedToolNames,
  }) =>
      TextBrainClient.convertToolsToOpenAi(
        declarations,
        allowedToolNames: allowedToolNames,
      );

  Future<String> runAgentTask({
    required AgentSettings settings,
    required String userPrompt,
    required InceptionToolRunner onToolCall,
    String memoryContext = '',
    List<Map<String, dynamic>>? priorHistory,
    int maxSteps = 22,
    String? customSystemPrompt,
    Set<String>? allowedToolNames,
    String? reasoningEffort,
  }) {
    final preset = textProviderPresetById('inception');
    return _client.runAgentTask(
      settings: settings,
      provider: ResolvedTextProvider(
        preset: preset,
        baseUrl: preset.baseUrl,
        apiKey: settings.inceptionApiKey,
        model: settings.inceptionModelId.trim().isEmpty
            ? preset.defaultModel
            : settings.inceptionModelId.trim(),
      ),
      userPrompt: userPrompt,
      onToolCall: onToolCall,
      memoryContext: memoryContext,
      priorHistory: priorHistory,
      maxSteps: maxSteps,
      customSystemPrompt: customSystemPrompt,
      allowedToolNames: allowedToolNames,
      reasoningEffort: reasoningEffort,
    );
  }
}
