import 'dart:async';

import 'package:flutter/services.dart';

import '../models/agent_models.dart';
import 'voice_client.dart';

/// Phone speech I/O for the Mercury Voice pipeline. Mercury itself is
/// a text model (no audio in/out), so the phone does STT and TTS and
/// Mercury is only the brain in the middle.
abstract class SpeechBridge {
  /// Start one recognition pass. Partial results arrive with
  /// [isFinal] false; the final transcript (or an error string such
  /// as 'no_match' / 'timeout' / 'busy') ends the pass.
  Future<void> startListening({
    required String locale,
    required void Function(String text, bool isFinal) onResult,
    required void Function(String error) onError,
  });

  Future<void> stopListening();

  /// Speak [text] and complete when TTS finishes (or errors).
  Future<void> speak(String text, {required String locale});

  Future<void> stopSpeaking();
}

/// Real bridge: Android SpeechRecognizer + TextToSpeech in
/// MercurySpeechEngine.kt, over the control channel + a dedicated
/// speech-events channel (separate from device events so the two
/// listeners never steal each other's sink).
class NativeSpeechBridge implements SpeechBridge {
  static const MethodChannel _control = MethodChannel('com.gema.agent/control');
  static const EventChannel _speechEvents =
      EventChannel('com.gema.agent/speech_events');

  StreamSubscription<dynamic>? _sub;
  void Function(String text, bool isFinal)? _onResult;
  void Function(String error)? _onError;
  Completer<void>? _speakCompleter;

  void _ensureSubscribed() {
    _sub ??= _speechEvents.receiveBroadcastStream().listen((event) {
      if (event is! Map) return;
      switch (event['type']) {
        case 'speech_result':
          _onResult?.call(
            event['text']?.toString() ?? '',
            event['final'] == true,
          );
        case 'speech_error':
          _onError?.call(event['error']?.toString() ?? 'unknown');
        case 'tts_done':
        case 'tts_error':
          final c = _speakCompleter;
          _speakCompleter = null;
          if (c != null && !c.isCompleted) c.complete();
      }
    });
  }

  @override
  Future<void> startListening({
    required String locale,
    required void Function(String text, bool isFinal) onResult,
    required void Function(String error) onError,
  }) async {
    _ensureSubscribed();
    _onResult = onResult;
    _onError = onError;
    await _control.invokeMethod('startSpeechRecognition', {'locale': locale});
  }

  @override
  Future<void> stopListening() async {
    _onResult = null;
    _onError = null;
    try {
      await _control.invokeMethod('stopSpeechRecognition');
    } catch (_) {}
  }

  @override
  Future<void> speak(String text, {required String locale}) async {
    _ensureSubscribed();
    final completer = Completer<void>();
    _speakCompleter = completer;
    try {
      await _control.invokeMethod('speakText', {'text': text, 'locale': locale});
    } catch (_) {
      if (!completer.isCompleted) completer.complete();
      return;
    }
    // Never hang a turn on a stuck TTS engine.
    await completer.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {},
    );
  }

  @override
  Future<void> stopSpeaking() async {
    final c = _speakCompleter;
    _speakCompleter = null;
    if (c != null && !c.isCompleted) c.complete();
    try {
      await _control.invokeMethod('stopSpeaking');
    } catch (_) {}
  }
}

/// Brain for one Mercury Voice turn: user text + session history in,
/// reply text out. The controller supplies this (Mercury text-brain
/// tool loop, same safety/confirm path as typed tasks).
typedef MercuryBrainRunner = Future<String> Function(
  String prompt,
  List<Map<String, dynamic>> history,
);

/// Mercury Voice as a [VoiceClient]: continuous listen loop of
/// phone STT -> Mercury brain -> phone TTS, turn by turn. This is a
/// pipeline, not a realtime socket: no barge-in while Rose speaks,
/// and screen frames are not streamed (tools can still read the
/// screen on demand through the brain's tool loop).
class MercuryVoiceClient extends VoiceClient {
  MercuryVoiceClient({required this._speech, required this._brain});

  final SpeechBridge _speech;
  final MercuryBrainRunner _brain;

  bool _connected = false;
  bool _busy = false;
  bool _listening = false;
  bool _muted = false;
  String _locale = 'hi-IN';
  int _consecutiveErrors = 0;
  final List<Map<String, dynamic>> _history = [];
  final List<String> _pendingPrompts = [];

  @override
  bool get isConnected => _connected;

  @override
  String get displayName => 'Mercury Voice';

  static String localeForLanguageMode(String languageMode) {
    final m = languageMode.toLowerCase();
    if (m.startsWith('english')) return 'en-IN';
    return 'hi-IN'; // Hindi + Hinglish both recognise best as hi-IN.
  }

  @override
  Future<void> connect(AgentSettings settings, {String memoryContext = ''}) async {
    _locale = localeForLanguageMode(settings.languageMode);
    _history.clear();
    _pendingPrompts.clear();
    _consecutiveErrors = 0;
    _busy = false;
    _muted = false;
    _connected = true;
    onSetupComplete?.call();
    unawaited(_listen());
  }

  @override
  Future<void> disconnect() async {
    _connected = false;
    _listening = false;
    _pendingPrompts.clear();
    await _speech.stopListening();
    await _speech.stopSpeaking();
  }

  /// Mute: stop listening/speaking now; unmute resumes the loop.
  Future<void> setMuted(bool muted) async {
    _muted = muted;
    if (muted) {
      _listening = false;
      await _speech.stopListening();
      await _speech.stopSpeaking();
    } else if (_connected && !_busy) {
      unawaited(_listen());
    }
  }

  Future<void> _listen() async {
    if (!_connected || _busy || _listening || _muted) return;
    _listening = true;
    try {
      await _speech.startListening(
        locale: _locale,
        onResult: (text, isFinal) {
          if (!_connected) return;
          if (!isFinal) {
            if (text.trim().isNotEmpty) onInputTranscript?.call(text, false);
            return;
          }
          _listening = false;
          _consecutiveErrors = 0;
          final trimmed = text.trim();
          if (trimmed.isEmpty) {
            unawaited(_listen());
            return;
          }
          onInputTranscript?.call(trimmed, true);
          unawaited(_runTurn(trimmed));
        },
        onError: (error) {
          _listening = false;
          if (!_connected || _busy) return;
          // Silence / no-match is normal in a continuous loop:
          // quietly listen again. Real failures surface after a few
          // retries instead of spinning forever.
          _consecutiveErrors++;
          if (_consecutiveErrors >= 5) {
            onError?.call(
              'Mercury Voice sun nahi pa raha ($error). Mic permission '
              'check karo, ya voice provider Gemini Live rakho.',
            );
            _connected = false;
            onDisconnected?.call();
            return;
          }
          unawaited(
            Future<void>.delayed(const Duration(milliseconds: 700), _listen),
          );
        },
      );
    } catch (e) {
      _listening = false;
      if (_connected) {
        onError?.call('Mercury Voice start nahi hua: $e');
        _connected = false;
        onDisconnected?.call();
      }
    }
  }

  Future<void> _runTurn(String prompt) async {
    if (_busy) {
      _pendingPrompts.add(prompt);
      return;
    }
    _busy = true;
    await _speech.stopListening();
    try {
      final reply = await _brain(
        prompt,
        List<Map<String, dynamic>>.from(_history),
      );
      if (!_connected) return;
      final spoken = reply.trim().isEmpty
          ? 'Samajh gaya.'
          : reply.trim();
      _history.add({'role': 'user', 'content': prompt});
      _history.add({'role': 'assistant', 'content': spoken});
      if (_history.length > 16) {
        _history.removeRange(0, _history.length - 16);
      }
      onOutputTranscript?.call(spoken, true);
      await _speech.speak(spoken, locale: _locale);
    } catch (e) {
      if (_connected) {
        onError?.call('Mercury Voice error: $e');
        const msg = 'Sorry, Mercury se jawab nahi aaya. Dobara bolo.';
        onOutputTranscript?.call(msg, true);
        try {
          await _speech.speak(msg, locale: _locale);
        } catch (_) {}
      }
    } finally {
      _busy = false;
      if (_connected) {
        onTurnComplete?.call();
        if (_pendingPrompts.isNotEmpty) {
          final next = _pendingPrompts.removeAt(0);
          unawaited(_runTurn(next));
        } else {
          unawaited(_listen());
        }
      }
    }
  }

  /// Mic PCM is not used: SpeechRecognizer owns the microphone.
  @override
  void sendAudioChunk(Uint8List pcm16k) {}

  /// No live screen stream in pipeline mode; the brain's tools read
  /// the screen on demand instead.
  @override
  Future<void> sendVideoFrame(String base64Jpeg) async {}

  @override
  void sendTextPrompt(String text) {
    if (!_connected || text.trim().isEmpty) return;
    unawaited(_runTurn(text.trim()));
  }
}
