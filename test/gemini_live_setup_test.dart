import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/models/agent_models.dart';
import 'package:rose_agent/services/gemini_live_client.dart';

void main() {
  group('GeminiLiveClient.buildSetupPayload', () {
    test('tunes VAD for Hinglish speech and enables resumption', () {
      final payload = GeminiLiveClient.buildSetupPayload(
        const AgentSettings(modelId: 'gemini-4-live'),
        systemPrompt: 'prompt',
      );
      final setup = payload['setup'] as Map<String, dynamic>;
      expect(setup['model'], 'models/gemini-4-live');

      final vad = (setup['realtimeInputConfig']
          as Map<String, dynamic>)['automaticActivityDetection']
          as Map<String, dynamic>;
      expect(vad['disabled'], isFalse);
      expect(vad['startOfSpeechSensitivity'], 'START_SENSITIVITY_HIGH');
      expect(vad['endOfSpeechSensitivity'], 'END_SENSITIVITY_LOW');
      expect(vad['prefixPaddingMs'], 300);
      expect(vad['silenceDurationMs'], 700);

      final ric = setup['realtimeInputConfig'] as Map<String, dynamic>;
      expect(ric['turnCoverage'], 'TURN_INCLUDES_ALL_INPUT');
      expect(ric['activityHandling'], 'START_OF_ACTIVITY_INTERRUPTS');

      // No handle on a fresh session, but resumption is requested.
      expect(setup['sessionResumption'], isEmpty);
    });

    test('passes resumption handle on reconnect', () {
      final payload = GeminiLiveClient.buildSetupPayload(
        const AgentSettings(),
        resumeHandle: 'handle-123',
      );
      final setup = payload['setup'] as Map<String, dynamic>;
      expect(
        (setup['sessionResumption'] as Map<String, dynamic>)['handle'],
        'handle-123',
      );
    });
  });
}
