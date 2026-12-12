import 'dart:typed_data';

import '../models/agent_models.dart';

typedef VoiceToolCallHandler = Future<Map<String, dynamic>> Function(
  String name,
  Map<String, dynamic> args,
);

/// Common surface for Rose's realtime voice providers: Gemini Live
/// (default) and OpenAI Realtime (testing phase). The controller
/// wires the same callbacks into both and picks one per session from
/// Settings, so switching provider never touches session logic.
///
/// Audio contract: mic input is PCM16 mono 16 kHz (what the Android
/// bridge records); output is PCM16 mono 24 kHz (what the bridge
/// plays). A provider needing another rate adapts internally.
abstract class VoiceClient {
  void Function()? onSetupComplete;
  void Function(Uint8List pcm24k)? onAudioOut;
  void Function(String text, bool finished)? onInputTranscript;
  void Function(String text, bool finished)? onOutputTranscript;
  void Function()? onInterrupted;
  void Function()? onTurnComplete;
  void Function(String message)? onError;
  void Function()? onDisconnected;
  void Function(int attempt)? onReconnecting;
  VoiceToolCallHandler? onToolCall;

  bool get isConnected;

  /// Short human label for status/transcript messages.
  String get displayName;

  Future<void> connect(AgentSettings settings, {String memoryContext = ''});
  Future<void> disconnect();
  void sendAudioChunk(Uint8List pcm16k);
  Future<void> sendVideoFrame(String base64Jpeg);
  void sendTextPrompt(String text);
}
