import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/models/agent_models.dart';
import 'package:rose_agent/services/openai_realtime_client.dart';

/// OpenAI Realtime is testing-phase: these mock-event tests are the
/// only verification so far (no live key). They pin the session
/// payload, audio upsampling, transcripts, barge-in and the
/// function_call -> function_call_output flow.
void main() {
  group('session payload', () {
    test('model, PCM16 24kHz, server VAD, tools', () {
      final payload = OpenAiRealtimeClient.buildSessionUpdate(
        const AgentSettings(openAiApiKey: 'sk-test'),
        systemPrompt: 'You are Rose.',
      );
      expect(payload['type'], 'session.update');
      final session = payload['session'] as Map<String, dynamic>;
      expect(session['model'], 'gpt-realtime-2.1');
      expect(session['instructions'], 'You are Rose.');
      final audio = session['audio'] as Map<String, dynamic>;
      final input = audio['input'] as Map<String, dynamic>;
      expect((input['format'] as Map)['rate'], 24000);
      expect((input['turn_detection'] as Map)['type'], 'server_vad');
      expect((input['turn_detection'] as Map)['interrupt_response'], isTrue);
      final output = audio['output'] as Map<String, dynamic>;
      expect((output['format'] as Map)['rate'], 24000);
      final tools = session['tools'] as List;
      expect(tools, isNotEmpty);
      expect((tools.first as Map)['type'], 'function');
      // Key never rides in the payload.
      expect(jsonEncode(payload), isNot(contains('sk-test')));
    });

    test('custom realtime model honoured', () {
      final payload = OpenAiRealtimeClient.buildSessionUpdate(
        const AgentSettings(openAiRealtimeModel: 'gpt-realtime-x'),
      );
      expect((payload['session'] as Map)['model'], 'gpt-realtime-x');
    });
  });

  group('upsample 16k -> 24k', () {
    test('length scales 3:2, endpoints preserved', () {
      final input = Int16List.fromList([0, 1000, -1000, 2000]);
      final out = OpenAiRealtimeClient.upsamplePcm16_16kTo24k(
        input.buffer.asUint8List(),
      );
      final samples = Int16List.view(out.buffer, out.offsetInBytes);
      expect(samples.length, 6);
      expect(samples.first, 0);
      // Linear interpolation between 0 and 1000 at pos 2/3.
      expect(samples[1], closeTo(667, 1));
    });

    test('empty stays empty', () {
      expect(
        OpenAiRealtimeClient.upsamplePcm16_16kTo24k(Uint8List(0)),
        isEmpty,
      );
    });
  });

  group('server events (mock)', () {
    late OpenAiRealtimeClient client;
    late List<Map<String, dynamic>> sent;

    setUp(() {
      client = OpenAiRealtimeClient();
      sent = [];
      client.testSink = sent;
    });

    test('session.updated completes setup once', () {
      var setups = 0;
      client.onSetupComplete = () => setups++;
      client.handleServerEvent({'type': 'session.created'});
      client.handleServerEvent({'type': 'session.updated'});
      expect(setups, 1);
    });

    test('audio delta -> onAudioOut bytes', () {
      Uint8List? got;
      client.onAudioOut = (pcm) => got = pcm;
      client.handleServerEvent({
        'type': 'response.output_audio.delta',
        'delta': base64Encode([1, 2, 3, 4]),
      });
      expect(got, [1, 2, 3, 4]);
    });

    test('transcripts: input completed, output delta+done', () {
      final inputs = <(String, bool)>[];
      final outputs = <(String, bool)>[];
      client.onInputTranscript = (t, f) => inputs.add((t, f));
      client.onOutputTranscript = (t, f) => outputs.add((t, f));
      client.handleServerEvent({
        'type': 'conversation.item.input_audio_transcription.completed',
        'transcript': 'screen dekho',
      });
      client.handleServerEvent({
        'type': 'response.output_audio_transcript.delta',
        'delta': 'Dekh ',
      });
      client.handleServerEvent({
        'type': 'response.output_audio_transcript.done',
        'transcript': 'Dekh liya.',
      });
      expect(inputs, [('screen dekho', true)]);
      expect(outputs.last, ('Dekh liya.', true));
    });

    test('speech_started is barge-in (interrupted)', () {
      var interrupted = 0;
      client.onInterrupted = () => interrupted++;
      client.handleServerEvent({'type': 'input_audio_buffer.speech_started'});
      expect(interrupted, 1);
    });

    test(
      'function call -> tool -> function_call_output + response.create',
      () async {
        String? toolName;
        client.onToolCall = (name, args) async {
          toolName = name;
          return {'ok': true, 'elements': 3};
        };
        client.handleServerEvent({
          'type': 'response.function_call_arguments.done',
          'name': 'get_screen_state',
          'call_id': 'call_1',
          'arguments': '{}',
        });
        await Future<void>.delayed(Duration.zero);
        expect(toolName, 'get_screen_state');
        expect(sent, hasLength(2));
        expect(sent[0]['type'], 'conversation.item.create');
        final item = sent[0]['item'] as Map;
        expect(item['type'], 'function_call_output');
        expect(item['call_id'], 'call_1');
        expect(jsonDecode(item['output'] as String)['ok'], isTrue);
        expect(sent[1]['type'], 'response.create');
      },
    );

    test('response.done with function_call is not turn-complete', () {
      var turns = 0;
      client.onTurnComplete = () => turns++;
      client.handleServerEvent({
        'type': 'response.done',
        'response': {
          'output': [
            {'type': 'function_call'},
          ],
        },
      });
      expect(turns, 0);
      client.handleServerEvent({
        'type': 'response.done',
        'response': {'output': <dynamic>[]},
      });
      expect(turns, 1);
    });

    test('error event surfaces message', () {
      String? error;
      client.onError = (m) => error = m;
      client.handleServerEvent({
        'type': 'error',
        'error': {'message': 'bad model'},
      });
      expect(error, contains('bad model'));
    });

    test('connect without key fails honestly', () async {
      final bare = OpenAiRealtimeClient();
      await expectLater(
        bare.connect(const AgentSettings()),
        throwsA(
          predicate<Exception>((e) => e.toString().contains('OpenAI API key')),
        ),
      );
    });
  });
}
