import 'dart:async';
import 'package:flutter/services.dart';
import '../models/agent_models.dart';

class DeviceBridge {
  static const MethodChannel _control = MethodChannel('com.gema.agent/control');
  static const EventChannel _audioIn = EventChannel('com.gema.agent/audio_in');
  static const EventChannel _cameraFrames =
      EventChannel('com.gema.agent/camera_frames');
  static const EventChannel _events = EventChannel('com.gema.agent/events');

  Stream<Uint8List>? _micStream;
  Stream<Uint8List>? _cameraStream;
  Stream<Map<dynamic, dynamic>>? _eventStream;

  Stream<Uint8List> get micAudioStream {
    _micStream ??= _audioIn.receiveBroadcastStream().map((event) {
      if (event is Uint8List) return event;
      if (event is List<int>) return Uint8List.fromList(event);
      return Uint8List(0);
    });
    return _micStream!;
  }

  Stream<Uint8List> get cameraFrameStream {
    _cameraStream ??= _cameraFrames.receiveBroadcastStream().map((event) {
      if (event is Uint8List) return event;
      if (event is List<int>) return Uint8List.fromList(event);
      return Uint8List(0);
    });
    return _cameraStream!;
  }

  Stream<Map<dynamic, dynamic>> get deviceEvents {
    _eventStream ??= _events.receiveBroadcastStream().map((event) {
      if (event is Map) return event;
      return <dynamic, dynamic>{};
    });
    return _eventStream!;
  }

  Future<PermissionSnapshot> getPermissions() async {
    final res = await _control.invokeMapMethod<dynamic, dynamic>('getPermissions');
    return PermissionSnapshot.fromMap(res ?? {});
  }

  Future<PermissionSnapshot> requestRuntimePermissions() async {
    final res = await _control
        .invokeMapMethod<dynamic, dynamic>('requestRuntimePermissions');
    return PermissionSnapshot.fromMap(res ?? {});
  }

  Future<bool> openPermissionSettings(String type) async {
    final res = await _control.invokeMethod<bool>(
      'openPermissionSettings',
      {'type': type},
    );
    return res ?? false;
  }

  Future<bool> requestDefaultAssistantRole() async {
    final res =
        await _control.invokeMethod<bool>('requestDefaultAssistantRole');
    return res ?? false;
  }

  Future<Map<String, dynamic>> consumePendingAssistWake() async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('consumePendingAssistWake');
    return res ?? {'wake': false};
  }

  Future<String?> consumePendingShare() async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('consumePendingShare');
    final txt = res?['text']?.toString();
    return (txt != null && txt.trim().isNotEmpty) ? txt : null;
  }

  Future<Map<String, dynamic>?> consumePendingShareImage() async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('consumePendingShareImage');
    final b64 = res?['base64']?.toString();
    if (b64 != null && b64.isNotEmpty) {
      return {
        'base64': b64,
        'caption': res?['caption']?.toString() ?? '',
      };
    }
    return null;
  }

  Future<bool> consumePendingDailyDigest() async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('consumePendingDailyDigest');
    return res?['digest'] == true;
  }

  Future<void> showDigestNotification(String title, String body) async {
    await _control.invokeMethod('showDigestNotification', {
      'title': title,
      'body': body,
    });
  }

  Future<void> setWakeWordConfig({
    required bool enabled,
    required double threshold,
  }) async {
    await _control.invokeMethod('setWakeWordConfig', {
      'enabled': enabled,
      'threshold': threshold,
    });
  }

  Future<void> setKeepScreenOn(bool enabled) async {
    await _control.invokeMethod('setKeepScreenOn', {'enabled': enabled});
  }

  Future<Map<String, dynamic>> authenticateBiometric(String reason) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'authenticateBiometric',
      {'reason': reason},
    );
    return res ?? {'ok': false};
  }

  // ---- Credential Locker (Update 9) ----
  // Secrets stay native. These calls move ids/fields/metadata only,
  // except vaultReveal which is vault-UI-only after biometric re-auth
  // and is never exposed to agent tools.

  Future<Map<String, dynamic>> _vaultCall(
    String method, [
    Map<String, dynamic>? args,
  ]) async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        method,
        args,
      );
      return res ?? {'ok': false, 'error': 'Vault jawab nahi diya'};
    } catch (e) {
      return {'ok': false, 'error': 'Vault unavailable: $e'};
    }
  }

  Future<Map<String, dynamic>> vaultStatus() => _vaultCall('vaultStatus');

  Future<Map<String, dynamic>> vaultCreate(String masterPassword) =>
      _vaultCall('vaultCreate', {'masterPassword': masterPassword});

  Future<Map<String, dynamic>> vaultUnlockMaster(String masterPassword) =>
      _vaultCall('vaultUnlockMaster', {'masterPassword': masterPassword});

  Future<Map<String, dynamic>> vaultUnlockBiometric() =>
      _vaultCall('vaultUnlockBiometric');

  Future<Map<String, dynamic>> vaultEnableBiometric() =>
      _vaultCall('vaultEnableBiometric');

  Future<Map<String, dynamic>> vaultDisableBiometric() =>
      _vaultCall('vaultDisableBiometric');

  Future<Map<String, dynamic>> vaultLock() => _vaultCall('vaultLock');

  Future<Map<String, dynamic>> vaultSetAutoLock(int minutes) =>
      _vaultCall('vaultSetAutoLock', {'minutes': minutes});

  Future<Map<String, dynamic>> vaultList({bool includeUsername = false}) =>
      _vaultCall('vaultList', {'includeUsername': includeUsername});

  Future<Map<String, dynamic>> vaultUpsert(Map<String, dynamic> entry) =>
      _vaultCall('vaultUpsert', entry);

  Future<Map<String, dynamic>> vaultDelete(String id) =>
      _vaultCall('vaultDelete', {'id': id});

  /// Vault UI only, after biometric re-auth. Never call from agent code.
  Future<Map<String, dynamic>> vaultReveal(String id) =>
      _vaultCall('vaultReveal', {'id': id});

  Future<Map<String, dynamic>> vaultCopyField(String id, String field) =>
      _vaultCall('vaultCopyField', {'id': id, 'field': field});

  /// Agent fill: id + field in, {filled, entryTitle} out. No secret.
  Future<Map<String, dynamic>> vaultFill(String id, String field) =>
      _vaultCall('vaultFill', {'id': id, 'field': field});

  Future<Map<String, dynamic>> vaultHealth() => _vaultCall('vaultHealth');

  Future<Map<String, dynamic>> vaultExport(String password) =>
      _vaultCall('vaultExport', {'password': password});

  Future<Map<String, dynamic>> vaultImport(
    String envelope,
    String password, {
    bool replace = false,
  }) => _vaultCall('vaultImport', {
    'envelope': envelope,
    'password': password,
    'replace': replace,
  });

  Future<void> setSecureScreen(bool enabled) async {
    try {
      await _control.invokeMethod('setSecureScreen', {'enabled': enabled});
    } catch (_) {}
  }

  Future<Map<String, dynamic>> getAppUsageStats({int limit = 12}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'getAppUsageStats',
      {'limit': limit},
    );
    return res ?? {'ok': false, 'apps': []};
  }

  Future<Map<String, dynamic>> createRoutine({
    required String title,
    required String triggerType,
    required String triggerParam,
    required String instruction,
    int cooldownSec = 1800,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('createRoutine', {
      'title': title,
      'triggerType': triggerType,
      'triggerParam': triggerParam,
      'instruction': instruction,
      'cooldownSec': cooldownSec,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> listRoutines({bool includeDisabled = true}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'listRoutines',
      {'includeDisabled': includeDisabled},
    );
    return res ?? {'ok': false, 'routines': []};
  }

  Future<Map<String, dynamic>> toggleRoutine(int id, bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'toggleRoutine',
      {'id': id, 'enabled': enabled},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> deleteRoutine(int id) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'deleteRoutine',
      {'id': id},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> createMacro({
    required String title,
    required String instruction,
    String iconName = 'bolt',
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('createMacro', {
      'title': title,
      'instruction': instruction,
      'iconName': iconName,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> listMacros() async {
    final res = await _control.invokeMapMethod<String, dynamic>('listMacros');
    return res ?? {'ok': false, 'macros': []};
  }

  Future<Map<String, dynamic>> deleteMacro(int id) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'deleteMacro',
      {'id': id},
    );
    return res ?? {'ok': false};
  }

  Future<String?> consumePendingSilentCron() async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('consumePendingSilentCron');
    final cp = res?['cronPrompt']?.toString();
    return (cp != null && cp.trim().isNotEmpty) ? cp : null;
  }

  Future<void> showOverlayResult(String text) async {
    await _control.invokeMethod('showOverlayResult', {'text': text});
  }

  Future<void> setMercuryNativePrefs({
    required bool silentUnlock,
    required bool showStandbyOverlay,
  }) async {
    await _control.invokeMethod('setMercuryNativePrefs', {
      'silentUnlock': silentUnlock,
      'showStandbyOverlay': showStandbyOverlay,
    });
  }

  // Audio Engine
  Future<bool> startAudio({bool speakerphone = true}) async {
    final res = await _control.invokeMethod<bool>(
      'startAudio',
      {'speakerphone': speakerphone},
    );
    return res ?? false;
  }

  Future<void> stopAudio() async {
    await _control.invokeMethod('stopAudio');
  }

  Future<void> playAudioChunk(Uint8List pcmBytes) async {
    await _control.invokeMethod('playAudioChunk', {'data': pcmBytes});
  }

  Future<void> flushAudio() async {
    await _control.invokeMethod('flushAudio');
  }

  Future<void> setMuted(bool muted) async {
    await _control.invokeMethod('setMuted', {'muted': muted});
  }

  Future<void> setSpeakerphone(bool enabled) async {
    await _control.invokeMethod('setSpeakerphone', {'enabled': enabled});
  }

  // Live Camera Vision
  Future<Map<String, dynamic>> startCameraVision({String facing = 'back'}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'startCameraVision',
      {'facing': facing},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> stopCameraVision() async {
    final res =
        await _control.invokeMapMethod<String, dynamic>('stopCameraVision');
    return res ?? {'ok': false};
  }

  // Foreground Service & Floating Overlay HUD
  Future<void> startOrUpdateService({
    required String statusText,
    required String state,
    required bool showOverlay,
    String mode = 'live',
  }) async {
    await _control.invokeMethod('startOrUpdateService', {
      'statusText': statusText,
      'state': state,
      'showOverlay': showOverlay,
      'mode': mode,
    });
  }

  Future<void> startStandbyService() async {
    await _control.invokeMethod('startStandbyService');
  }

  Future<void> stopService() async {
    await _control.invokeMethod('stopService');
  }

  Future<void> moveToBackground() async {
    await _control.invokeMethod('moveToBackground');
  }

  // Accessibility & Screen Control
  Future<Map<String, dynamic>> getScreenState({bool includeAll = false}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'getScreenState',
      {'includeAll': includeAll},
    );
    return res ?? {'ok': false, 'error': 'Empty response'};
  }

  Future<Map<String, dynamic>> captureScreenshot({
    int maxWidth = 720,
    int quality = 60,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'captureScreenshot',
      {'maxWidth': maxWidth, 'quality': quality},
    );
    return res ?? {'ok': false, 'error': 'Empty response'};
  }

  Future<Map<String, dynamic>> wakeScreen({bool requireUnlock = true}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'wakeScreen',
      {'requireUnlock': requireUnlock},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> tap({
    required double x,
    required double y,
    bool doubleTap = false,
    bool longPress = false,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('tap', {
      'x': x,
      'y': y,
      'doubleTap': doubleTap,
      'longPress': longPress,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> tapElement({
    String? elementId,
    String? query,
    bool longPress = false,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('tapElement', {
      'elementId': elementId,
      'query': query,
      'longPress': longPress,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> swipe({
    required double startX,
    required double startY,
    required double endX,
    required double endY,
    int durationMs = 350,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('swipe', {
      'startX': startX,
      'startY': startY,
      'endX': endX,
      'endY': endY,
      'durationMs': durationMs,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> scroll({
    required String direction,
    double distance = 0.55,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('scroll', {
      'direction': direction,
      'distance': distance,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> typeText({
    required String text,
    String? elementId,
    String? query,
    bool append = false,
    bool submit = false,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('typeText', {
      'text': text,
      'elementId': elementId,
      'query': query,
      'append': append,
      'submit': submit,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> pressGlobalKey(String key) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'pressGlobalKey',
      {'key': key},
    );
    return res ?? {'ok': false};
  }

  // Apps & System
  Future<Map<String, dynamic>> listInstalledApps({String? query}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'listInstalledApps',
      {'query': query},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> openApp(String app) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'openApp',
      {'app': app},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> openUrl(String url) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'openUrl',
      {'url': url},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> openSystemSettings(String section) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'openSystemSettings',
      {'section': section},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setFlashlight(bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'setFlashlight',
      {'enabled': enabled},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> controlVolume({
    required String stream,
    int? percent,
    String? direction,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'controlVolume',
      {
        'stream': stream,
        'percent': percent,
        'direction': direction,
      },
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setRingerMode(String mode) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'setRingerMode',
      {'mode': mode},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> mediaControl(String action) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'mediaControl',
      {'action': action},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setBrightness(int percent) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'setBrightness',
      {'percent': percent},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> getClipboard() async {
    final res =
        await _control.invokeMapMethod<String, dynamic>('getClipboard');
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setClipboard(String text) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'setClipboard',
      {'text': text},
    );
    return res ?? {'ok': false};
  }

  // ---- Phone ↔ PC handoff (Update 7) ----------------------------------
  // All degrade gracefully on builds/phones without the native side.

  Future<String?> getHandoffDir() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'getHandoffDir',
      );
      if (res == null || res['ok'] != true) return null;
      return res['path']?.toString();
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  Future<Map<String, dynamic>> openHandoffFile(String path) async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'openHandoffFile',
        {'path': path},
      );
      return res ?? {'ok': false};
    } on MissingPluginException {
      return {'ok': false, 'error': 'Native side unavailable'};
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message};
    }
  }

  /// System document picker; the picked file is copied into the
  /// handoff folder natively. Returns {ok, name, path, sizeBytes} or
  /// {ok:false, cancelled:true}.
  Future<Map<String, dynamic>> pickHandoffFile() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'pickHandoffFile',
      );
      return res ?? {'ok': false};
    } on MissingPluginException {
      return {'ok': false, 'error': 'Native side unavailable'};
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message};
    }
  }

  /// Gallery picker for one-shot vision (Update 8). Native side
  /// downscales to max 1024px JPEG and returns {ok, base64}; the
  /// photo is not stored anywhere.
  Future<Map<String, dynamic>> pickVisionImage() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'pickVisionImage',
      );
      return res ?? {'ok': false};
    } on MissingPluginException {
      return {'ok': false, 'error': 'Native side unavailable'};
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message};
    }
  }

  Future<bool> startFindMyPhone() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'startFindMyPhone',
      );
      return res?['ok'] == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> stopFindMyPhone() async {
    try {
      await _control.invokeMethod('stopFindMyPhone');
    } catch (_) {}
  }

  Future<Map<String, dynamic>> searchContacts(String query) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'searchContacts',
      {'query': query},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> makeCall(String target,
      {bool directCall = true}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'makeCall',
      {'target': target, 'directCall': directCall},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> composeMessage({
    required String channel,
    required String recipient,
    required String message,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'composeMessage',
      {
        'channel': channel,
        'recipient': recipient,
        'message': message,
      },
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setAlarm({
    required int hour,
    required int minute,
    String? label,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('setAlarm', {
      'hour': hour,
      'minute': minute,
      'label': label,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setTimer({
    required int seconds,
    String? label,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('setTimer', {
      'seconds': seconds,
      'label': label,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> getDeviceStatus() async {
    final res =
        await _control.invokeMapMethod<String, dynamic>('getDeviceStatus');
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> getNotifications({int limit = 20}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'getNotifications',
      {'limit': limit},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> replyToNotification({
    required String key,
    required String replyText,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'replyToNotification',
      {'key': key, 'replyText': replyText},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> dismissNotification(String key) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'dismissNotification',
      {'key': key},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> openNotification(String key) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'openNotification',
      {'key': key},
    );
    return res ?? {'ok': false};
  }

  /// Capped 24h notification history for the Morning Brief. Degrades to
  /// an empty list on builds/phones where the native side is unavailable.
  Future<Map<String, dynamic>> getNotificationHistory({
    int limit = 100,
  }) async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'getNotificationHistory',
        {'limit': limit},
      );
      return res ?? {'ok': false, 'notifications': []};
    } on MissingPluginException {
      return {'ok': false, 'notifications': []};
    } on PlatformException {
      return {'ok': false, 'notifications': []};
    }
  }

  Future<bool> clearNotificationHistory() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'clearNotificationHistory',
      );
      return res?['ok'] == true;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<void> setNotificationHistoryEnabled(bool enabled) async {
    try {
      await _control.invokeMethod(
        'setNotificationHistoryEnabled',
        {'enabled': enabled},
      );
    } on MissingPluginException {
      // Older native build: history simply stays unavailable.
    } on PlatformException {
      // Best effort sync of the user's opt-in choice.
    }
  }

  // Offline Hinglish mode (Update 3). All degrade gracefully on builds
  // or phones where the native side is unavailable.

  Future<Map<String, dynamic>> getConnectivityStatus() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'getConnectivityStatus',
      );
      return res ?? {'ok': false, 'isOnline': false};
    } on MissingPluginException {
      return {'ok': false, 'isOnline': false};
    } on PlatformException {
      return {'ok': false, 'isOnline': false};
    }
  }

  Future<Map<String, dynamic>> getOfflineSpeechStatus() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'getOfflineSpeechStatus',
      );
      return res ?? {'ok': false};
    } on MissingPluginException {
      return {'ok': false};
    } on PlatformException {
      return {'ok': false};
    }
  }

  /// One utterance via the phone's built-in recognizer (hi-IN,
  /// prefer-offline). Resolves with {ok, text, alternatives,
  /// recognizerMode} or {ok:false, errorCode, error} in Hinglish.
  Future<Map<String, dynamic>> startOfflineSpeechRecognition() async {
    try {
      final res = await _control
          .invokeMapMethod<String, dynamic>('startOfflineSpeechRecognition')
          .timeout(const Duration(seconds: 25));
      return res ??
          {
            'ok': false,
            'errorCode': 'recognizer_error',
            'error': 'Sunna start nahi hua. Type karke command de do.',
          };
    } on MissingPluginException {
      return {
        'ok': false,
        'errorCode': 'recognizer_unavailable',
        'error': 'Is build me offline voice available nahi hai. '
            'Type karke command de do.',
      };
    } on PlatformException catch (e) {
      return {
        'ok': false,
        'errorCode': 'recognizer_error',
        'error': e.message ?? 'Sunne me dikkat aayi. Type karke try karo.',
      };
    } on TimeoutException {
      await stopOfflineSpeechRecognition();
      return {
        'ok': false,
        'errorCode': 'speech_timeout',
        'error': 'Kuch suna nahi. Dobara bolo ya type kar do.',
      };
    }
  }

  Future<void> stopOfflineSpeechRecognition() async {
    try {
      await _control.invokeMethod('stopOfflineSpeechRecognition');
    } on MissingPluginException {
      // Nothing to stop on older native builds.
    } on PlatformException {
      // Best effort.
    }
  }

  /// Speak [text] with Android TTS (hi-IN, fallback en-IN/default).
  Future<Map<String, dynamic>> speakOfflineText(String text) async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'speakOfflineText',
        {'text': text},
      );
      return res ?? {'ok': false};
    } on MissingPluginException {
      return {'ok': false};
    } on PlatformException {
      return {'ok': false};
    }
  }

  Future<void> stopOfflineSpeaking() async {
    try {
      await _control.invokeMethod('stopOfflineSpeaking');
    } on MissingPluginException {
      // Nothing to stop on older native builds.
    } on PlatformException {
      // Best effort.
    }
  }

  // Macro Recorder live capture (Update 4). Clicks only, element-based;
  // typed/password text is never captured on the native side.
  Future<Map<String, dynamic>> startMacroRecording() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'startMacroRecording',
      );
      return res ?? {'ok': false};
    } on MissingPluginException {
      return {'ok': false, 'error': 'Is build me live recording nahi hai.'};
    } on PlatformException catch (e) {
      return {'ok': false, 'error': e.message ?? 'Recording start nahi hua.'};
    }
  }

  Future<Map<String, dynamic>> stopMacroRecording() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'stopMacroRecording',
      );
      return res ?? {'ok': false, 'steps': []};
    } on MissingPluginException {
      return {'ok': false, 'steps': []};
    } on PlatformException {
      return {'ok': false, 'steps': []};
    }
  }

  Future<Map<String, dynamic>> getMacroRecordingStatus() async {
    try {
      final res = await _control.invokeMapMethod<String, dynamic>(
        'getMacroRecordingStatus',
      );
      return res ?? {'ok': false, 'recording': false};
    } on MissingPluginException {
      return {'ok': false, 'recording': false};
    } on PlatformException {
      return {'ok': false, 'recording': false};
    }
  }

  // SQLite Vector Memory & Cron Jobs
  Future<Map<String, dynamic>> saveMemory({
    required String content,
    String category = 'fact',
    int importance = 3,
    String tags = '',
    String? apiKey,
    int? expiresAtMs,
    bool pinned = false,
    String source = '',
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('saveMemory', {
      'content': content,
      'category': category,
      'importance': importance,
      'tags': tags,
      'apiKey': apiKey,
      'expiresAt': expiresAtMs,
      'pinned': pinned,
      'source': source,
    });
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> searchMemory({
    required String query,
    String? category,
    int limit = 8,
    String? apiKey,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('searchMemory', {
      'query': query,
      'category': category,
      'limit': limit,
      'apiKey': apiKey,
    });
    return res ?? {'ok': false, 'memories': []};
  }

  Future<Map<String, dynamic>> listMemories({int limit = 30}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'listMemories',
      {'limit': limit},
    );
    return res ?? {'ok': false, 'memories': []};
  }

  Future<Map<String, dynamic>> deleteMemory(int id) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'deleteMemory',
      {'id': id},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> updateMemory({
    required int id,
    required String content,
    String category = 'fact',
    String tags = '',
    int importance = 3,
    int? expiresAtMs,
    bool clearExpiry = false,
    bool pinned = false,
    String? apiKey,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'updateMemory',
      {
        'id': id,
        'content': content,
        'category': category,
        'tags': tags,
        'importance': importance,
        'expiresAt': expiresAtMs,
        'clearExpiry': clearExpiry,
        'pinned': pinned,
        'apiKey': apiKey,
      },
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setMemoryPinned(int id, bool pinned) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'setMemoryPinned',
      {'id': id, 'pinned': pinned},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> deleteExpiredMemories() async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'deleteExpiredMemories',
    );
    return res ?? {'ok': false, 'deleted': 0};
  }

  Future<Map<String, dynamic>> deleteAllMemories() async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'deleteAllMemories',
    );
    return res ?? {'ok': false, 'deleted': 0};
  }

  Future<Map<String, dynamic>> setUserProfile({
    required String key,
    required String value,
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'setUserProfile',
      {'key': key, 'value': value},
    );
    return res ?? {'ok': false};
  }

  Future<String> getMemoryContextSnapshot() async {
    final res =
        await _control.invokeMethod<String>('getMemoryContextSnapshot');
    return res ?? '';
  }

  Future<Map<String, dynamic>> createCronJob({
    required String title,
    required String instruction,
    required String scheduleType,
    required String scheduleValue,
    bool autoExecute = false,
    String actionType = 'agent',
    String actionTarget = '',
  }) async {
    final res = await _control.invokeMapMethod<String, dynamic>('createCronJob', {
      'title': title,
      'instruction': instruction,
      'scheduleType': scheduleType,
      'scheduleValue': scheduleValue,
      'autoExecute': autoExecute,
      'actionType': actionType,
      'actionTarget': actionTarget,
    });
    return res ?? {'ok': false};
  }

  Future<int> processDueCronJobs() async {
    final res =
        await _control.invokeMapMethod<String, dynamic>('processDueCronJobs');
    return (res?['triggered'] as num?)?.toInt() ?? 0;
  }

  Future<Map<String, dynamic>> listCronJobs({bool includeDisabled = true}) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'listCronJobs',
      {'includeDisabled': includeDisabled},
    );
    return res ?? {'ok': false, 'reminders': []};
  }

  Future<Map<String, dynamic>> toggleCronJob(int id, bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'toggleCronJob',
      {'id': id, 'enabled': enabled},
    );
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> deleteCronJob(int id) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
      'deleteCronJob',
      {'id': id},
    );
    return res ?? {'ok': false};
  }

  // Deep Local ADB Control (127.0.0.1:5555)
  Future<Map<String, dynamic>> getAdbStatus() async {
    final res = await _control.invokeMapMethod<String, dynamic>('getAdbStatus');
    return res ?? {'portOpen': false, 'authorized': false};
  }

  Future<Map<String, dynamic>> connectLocalAdb() async {
    final res =
        await _control.invokeMapMethod<String, dynamic>('connectLocalAdb');
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> grantSelfDeepPermissions() async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('grantSelfDeepPermissions');
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> toggleWifi(bool enabled) async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('toggleWifi', {'enabled': enabled});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> toggleMobileData(bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
        'toggleMobileData', {'enabled': enabled});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> toggleBluetooth(bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
        'toggleBluetooth', {'enabled': enabled});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> toggleAirplaneMode(bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
        'toggleAirplaneMode', {'enabled': enabled});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> toggleLocation(bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
        'toggleLocation', {'enabled': enabled});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> toggleDarkMode(bool enabled) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
        'toggleDarkMode', {'enabled': enabled});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> setScreenTimeout(int seconds) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
        'setScreenTimeout', {'seconds': seconds});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> controlStatusBar(String action) async {
    final res = await _control.invokeMapMethod<String, dynamic>(
        'controlStatusBar', {'action': action});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> forceStopApp(String app) async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('forceStopApp', {'app': app});
    return res ?? {'ok': false};
  }

  Future<Map<String, dynamic>> runAdbShell(String command) async {
    final res = await _control
        .invokeMapMethod<String, dynamic>('runAdbShell', {'command': command});
    return res ?? {'ok': false};
  }

  Future<bool> saveSecureSecrets(Map<String, String> secrets) async {
    try {
      final res = await _control.invokeMethod<bool>(
        'saveSecureSecrets',
        {'secrets': secrets},
      );
      return res ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  Future<Map<String, String>> loadSecureSecrets(List<String> keys) async {
    try {
      final res = await _control.invokeMapMethod<dynamic, dynamic>(
        'loadSecureSecrets',
        {'keys': keys},
      );
      if (res == null) return const {};
      return res.map((k, v) => MapEntry(k.toString(), v?.toString() ?? ''));
    } on MissingPluginException {
      return const {};
    } on PlatformException {
      return const {};
    }
  }
}
