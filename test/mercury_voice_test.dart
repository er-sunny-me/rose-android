import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/models/agent_models.dart';
import 'package:rose_agent/services/mercury_voice_client.dart';

class FakeSpeechBridge implements SpeechBridge {
  void Function(String text, bool isFinal)? onResult;
  void Function(String error)? onError;
  int listenStarts = 0;
  final List<String> spoken = [];
  String? lastLocale;

  @override
  Future<void> startListening({
    required String locale,
    required void Function(String text, bool isFinal) onResult,
    required void Function(String error) onError,
  }) async {
    listenStarts++;
    lastLocale = locale;
    this.onResult = onResult;
    this.onError = onError;
  }

  @override
  Future<void> stopListening() async {}

  @override
  Future<void> speak(String text, {required String locale}) async {
    spoken.add(text);
  }

  @override
  Future<void> stopSpeaking() async {}
}

void main() {
  test('settings: mercury voice provider + model persist hota hai', () {
    const s = AgentSettings(
      voiceProviderId: 'mercury',
      mercuryVoiceModel: 'mercury-voice',
    );
    final restored = AgentSettings.fromJsonString(jsonEncode(s.toJson()));
    expect(restored.voiceProviderId, 'mercury');
    expect(restored.mercuryVoiceModel, 'mercury-voice');
    // Purani saves (field absent): default gemini + mercury-voice.
    final legacy = AgentSettings.fromJsonString('{}');
    expect(legacy.voiceProviderId, 'gemini');
    expect(legacy.mercuryVoiceModel, 'mercury-voice');
  });

  test('locale: Hinglish/Hindi hi-IN, English en-IN', () {
    expect(
      MercuryVoiceClient.localeForLanguageMode('Hinglish (Hindi + English)'),
      'hi-IN',
    );
    expect(MercuryVoiceClient.localeForLanguageMode('Hindi'), 'hi-IN');
    expect(MercuryVoiceClient.localeForLanguageMode('English'), 'en-IN');
  });

  test('pipeline turn: STT final -> brain -> TTS -> dobara sunna', () async {
    final speech = FakeSpeechBridge();
    final prompts = <String>[];
    final histories = <int>[];
    final client = MercuryVoiceClient(
      speech: speech,
      brain: (prompt, history) async {
        prompts.add(prompt);
        histories.add(history.length);
        return 'Jawab: $prompt';
      },
    );
    final input = <String>[];
    final output = <String>[];
    var setup = false;
    var turns = 0;
    client.onSetupComplete = () => setup = true;
    client.onInputTranscript = (text, finished) {
      if (finished) input.add(text);
    };
    client.onOutputTranscript = (text, finished) => output.add(text);
    client.onTurnComplete = () => turns++;

    await client.connect(const AgentSettings(voiceProviderId: 'mercury'));
    await Future<void>.delayed(Duration.zero);
    expect(setup, isTrue);
    expect(client.isConnected, isTrue);
    expect(speech.listenStarts, 1);
    expect(speech.lastLocale, 'hi-IN');

    speech.onResult!('torch on karo', false);
    speech.onResult!('torch on karo', true);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(input, ['torch on karo']);
    expect(prompts, ['torch on karo']);
    expect(output, ['Jawab: torch on karo']);
    expect(speech.spoken, ['Jawab: torch on karo']);
    expect(turns, 1);
    // Turn ke baad continuous loop dobara sunta hai.
    expect(speech.listenStarts, 2);

    // Dusra turn history ke saath jata hai.
    speech.onResult!('band karo', true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(histories.last, 2);
    expect(speech.spoken.last, 'Jawab: band karo');

    await client.disconnect();
    expect(client.isConnected, isFalse);
  });

  test('STT no-match par loop chup-chaap dobara sunta hai', () async {
    final speech = FakeSpeechBridge();
    final client = MercuryVoiceClient(
      speech: speech,
      brain: (prompt, history) async => 'ok',
    );
    var errors = 0;
    client.onError = (_) => errors++;
    await client.connect(const AgentSettings(voiceProviderId: 'mercury'));
    await Future<void>.delayed(Duration.zero);
    speech.onError!('no_match');
    await Future<void>.delayed(const Duration(milliseconds: 800));
    expect(errors, 0);
    expect(speech.listenStarts, 2);
    await client.disconnect();
  });

  test('brain fail ho to sorry bolta hai, session zinda rehta hai', () async {
    final speech = FakeSpeechBridge();
    final client = MercuryVoiceClient(
      speech: speech,
      brain: (prompt, history) async => throw Exception('api down'),
    );
    final errors = <String>[];
    client.onError = errors.add;
    await client.connect(const AgentSettings(voiceProviderId: 'mercury'));
    await Future<void>.delayed(Duration.zero);
    speech.onResult!('hello', true);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(errors.single, contains('api down'));
    expect(speech.spoken.single, contains('Sorry'));
    expect(client.isConnected, isTrue);
    expect(speech.listenStarts, 2);
    await client.disconnect();
  });
}
