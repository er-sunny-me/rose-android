import 'dart:convert';
import 'dart:typed_data';

import '../services/action_safety.dart';

enum AgentSessionState { idle, connecting, listening, speaking, acting, error }

enum TranscriptSpeaker { user, agent, system }

class TranscriptEntry {
  final String id;
  final TranscriptSpeaker speaker;
  String text;
  final DateTime timestamp;
  bool isPartial;

  TranscriptEntry({
    required this.id,
    required this.speaker,
    required this.text,
    required this.timestamp,
    this.isPartial = false,
  });
}

enum ActionStatus { running, success, failed, denied, blocked }

class ActionLogEntry {
  final String id;
  final String toolName;
  final String argsSummary;
  ActionStatus status;
  String? resultSummary;
  Uint8List? beforeShot;
  Uint8List? afterShot;
  final DateTime timestamp;

  ActionLogEntry({
    required this.id,
    required this.toolName,
    required this.argsSummary,
    this.status = ActionStatus.running,
    this.resultSummary,
    this.beforeShot,
    this.afterShot,
    required this.timestamp,
  });
}

class PermissionSnapshot {
  final bool microphone;
  final bool camera;
  final bool accessibility;
  final bool defaultAssistant;
  final bool exactAlarm;
  final bool writeSecureSettings;
  final bool batteryUnrestricted;
  final bool overlay;
  final bool notificationListener;
  final bool postNotifications;
  final bool contacts;
  final bool callPhone;
  final bool writeSettings;
  final bool dndPolicy;

  const PermissionSnapshot({
    this.microphone = false,
    this.camera = false,
    this.accessibility = false,
    this.defaultAssistant = false,
    this.exactAlarm = false,
    this.writeSecureSettings = false,
    this.batteryUnrestricted = false,
    this.overlay = false,
    this.notificationListener = false,
    this.postNotifications = false,
    this.contacts = false,
    this.callPhone = false,
    this.writeSettings = false,
    this.dndPolicy = false,
  });

  factory PermissionSnapshot.fromMap(Map<dynamic, dynamic> map) {
    return PermissionSnapshot(
      microphone: map['microphone'] == true,
      camera: map['camera'] == true,
      accessibility: map['accessibility'] == true,
      defaultAssistant: map['defaultAssistant'] == true,
      exactAlarm: map['exactAlarm'] == true,
      writeSecureSettings: map['writeSecureSettings'] == true,
      batteryUnrestricted: map['batteryUnrestricted'] == true,
      overlay: map['overlay'] == true,
      notificationListener: map['notificationListener'] == true,
      postNotifications: map['postNotifications'] == true,
      contacts: map['contacts'] == true,
      callPhone: map['callPhone'] == true,
      writeSettings: map['writeSettings'] == true,
      dndPolicy: map['dndPolicy'] == true,
    );
  }

  bool get coreReady => microphone && accessibility;
}

class AgentSettings {
  final String apiKey;
  final String modelId;
  final String voiceName;
  final String languageMode;
  final bool sendScreenshots;
  final bool showFloatingOverlay;
  final bool speakerphone;
  final bool confirmSensitiveActions;
  final SafetyMode safetyMode;
  final bool confirmSendMessages;
  final bool confirmDeleteActions;
  final bool confirmSettingsChanges;
  final bool keepAliveInBackground;
  final bool continuousScreenStream;
  final String inceptionApiKey;
  final String inceptionModelId;
  final bool useInceptionForNonVoice;
  final bool mercuryAutoNotifications;
  final bool mercuryAutoMemory;
  final bool mercurySilentUnlock;
  final bool mercuryPopupRecovery;
  final bool biometricUpiGate;
  final bool captureActionTimeline;
  final String pcBridgeUrl;
  final String pcBridgeToken;
  final bool wakeWordEnabled;
  final double wakeWordThreshold;
  final String tavilyApiKey;
  final String mercuryReasoningEffort;
  final bool morningBriefEnabled;
  final String morningBriefTime;
  final bool morningBriefCreatorMode;
  final bool morningBriefIncludePromo;
  final bool notificationHistoryEnabled;
  // Multi-provider TEXT brain (non-voice only; voice stays Gemini Live).
  // Default 'inception' preserves the pre-existing Mercury behaviour.
  final String textProviderId;
  final String textProviderModel;
  final String textProviderBaseUrl;
  final String openAiApiKey;
  final String openRouterApiKey;
  final String customProviderApiKey;
  final String nvidiaApiKey;
  final String cloudflareApiKey;
  final String zAiApiKey;
  final String cloudflareAccountId;
  // Per-preset model choices (preset id -> model id), so switching
  // provider never carries another provider's model name along.
  final Map<String, String> textProviderModels;
  // Custom provider (user's own endpoint): wire format + base + model.
  // Its key is customProviderApiKey above.
  final String customProviderFormat; // openai | anthropic | gemini
  final String customProviderBaseUrl;
  final String customProviderModel;
  // Voice provider: 'gemini' (default, Gemini Live), 'openai'
  // (OpenAI Realtime, testing phase) or 'mercury' (Mercury Voice:
  // phone STT/TTS + Mercury text brain). openAiApiKey above is the
  // Realtime key; Mercury Voice reuses inceptionApiKey.
  final String voiceProviderId;
  final String openAiRealtimeModel;
  // Mercury Voice model id (editable; docs list 'mercury-voice').
  final String mercuryVoiceModel;

  const AgentSettings({
    this.apiKey = '',
    this.modelId = 'gemini-4-live',
    this.voiceName = 'Aoede',
    this.languageMode = 'Hinglish (Hindi + English)',
    this.sendScreenshots = true,
    this.showFloatingOverlay = true,
    this.speakerphone = true,
    this.confirmSensitiveActions = true,
    this.safetyMode = SafetyMode.safe,
    this.confirmSendMessages = true,
    this.confirmDeleteActions = true,
    this.confirmSettingsChanges = true,
    this.keepAliveInBackground = true,
    this.continuousScreenStream = false,
    this.inceptionApiKey = '',
    this.inceptionModelId = 'mercury-3',
    this.useInceptionForNonVoice = true,
    this.mercuryAutoNotifications = true,
    this.mercuryAutoMemory = true,
    this.mercurySilentUnlock = true,
    this.mercuryPopupRecovery = true,
    this.biometricUpiGate = true,
    this.captureActionTimeline = true,
    this.pcBridgeUrl = '',
    this.pcBridgeToken = '',
    this.wakeWordEnabled = true,
    this.wakeWordThreshold = 0.40,
    this.tavilyApiKey = '',
    this.mercuryReasoningEffort = 'high',
    this.morningBriefEnabled = true,
    this.morningBriefTime = '08:00',
    this.morningBriefCreatorMode = true,
    this.morningBriefIncludePromo = false,
    this.notificationHistoryEnabled = true,
    this.textProviderId = 'inception',
    this.textProviderModel = '',
    this.textProviderBaseUrl = '',
    this.openAiApiKey = '',
    this.openRouterApiKey = '',
    this.customProviderApiKey = '',
    this.nvidiaApiKey = '',
    this.cloudflareApiKey = '',
    this.zAiApiKey = '',
    this.cloudflareAccountId = '',
    this.textProviderModels = const {},
    this.customProviderFormat = 'openai',
    this.customProviderBaseUrl = '',
    this.customProviderModel = '',
    this.voiceProviderId = 'gemini',
    this.openAiRealtimeModel = 'gpt-realtime-2.1',
    this.mercuryVoiceModel = 'mercury-voice',
  });

  static const List<String> reasoningEfforts = ['low', 'medium', 'high'];

  static const List<String> availableInceptionModels = [
    'mercury-3',
    'mercury-2.5',
    'mercury-2',
  ];

  static const List<String> availableVoices = [
    'Aoede',
    'Charon',
    'Fenrir',
    'Kore',
    'Puck',
  ];

  static const List<String> defaultModels = [
    'gemini-4-live',
    'gemini-3.8-live',
    'gemini-3.8-live-extended-thinking',
  ];

  static const List<String> languageModes = [
    'Hinglish (Hindi + English)',
    'Hindi',
    'English',
  ];

  SafetyPreferences get safetyPreferences => SafetyPreferences(
    mode: safetyMode,
    confirmSendMessages: confirmSendMessages,
    confirmDelete: confirmDeleteActions,
    confirmSettingsChanges: confirmSettingsChanges,
  );

  AgentSettings copyWith({
    String? apiKey,
    String? modelId,
    String? voiceName,
    String? languageMode,
    bool? sendScreenshots,
    bool? showFloatingOverlay,
    bool? speakerphone,
    bool? confirmSensitiveActions,
    SafetyMode? safetyMode,
    bool? confirmSendMessages,
    bool? confirmDeleteActions,
    bool? confirmSettingsChanges,
    bool? keepAliveInBackground,
    bool? continuousScreenStream,
    String? inceptionApiKey,
    String? inceptionModelId,
    bool? useInceptionForNonVoice,
    bool? mercuryAutoNotifications,
    bool? mercuryAutoMemory,
    bool? mercurySilentUnlock,
    bool? mercuryPopupRecovery,
    bool? biometricUpiGate,
    bool? captureActionTimeline,
    String? pcBridgeUrl,
    String? pcBridgeToken,
    bool? wakeWordEnabled,
    double? wakeWordThreshold,
    String? tavilyApiKey,
    String? mercuryReasoningEffort,
    bool? morningBriefEnabled,
    String? morningBriefTime,
    bool? morningBriefCreatorMode,
    bool? morningBriefIncludePromo,
    bool? notificationHistoryEnabled,
    String? textProviderId,
    String? textProviderModel,
    String? textProviderBaseUrl,
    String? openAiApiKey,
    String? openRouterApiKey,
    String? customProviderApiKey,
    String? nvidiaApiKey,
    String? cloudflareApiKey,
    String? zAiApiKey,
    String? cloudflareAccountId,
    Map<String, String>? textProviderModels,
    String? customProviderFormat,
    String? customProviderBaseUrl,
    String? customProviderModel,
    String? voiceProviderId,
    String? openAiRealtimeModel,
    String? mercuryVoiceModel,
  }) {
    return AgentSettings(
      apiKey: apiKey ?? this.apiKey,
      modelId: modelId ?? this.modelId,
      voiceName: voiceName ?? this.voiceName,
      languageMode: languageMode ?? this.languageMode,
      sendScreenshots: sendScreenshots ?? this.sendScreenshots,
      showFloatingOverlay: showFloatingOverlay ?? this.showFloatingOverlay,
      speakerphone: speakerphone ?? this.speakerphone,
      confirmSensitiveActions:
          confirmSensitiveActions ?? this.confirmSensitiveActions,
      safetyMode: safetyMode ?? this.safetyMode,
      confirmSendMessages: confirmSendMessages ?? this.confirmSendMessages,
      confirmDeleteActions: confirmDeleteActions ?? this.confirmDeleteActions,
      confirmSettingsChanges:
          confirmSettingsChanges ?? this.confirmSettingsChanges,
      keepAliveInBackground:
          keepAliveInBackground ?? this.keepAliveInBackground,
      continuousScreenStream:
          continuousScreenStream ?? this.continuousScreenStream,
      inceptionApiKey: inceptionApiKey ?? this.inceptionApiKey,
      inceptionModelId: inceptionModelId ?? this.inceptionModelId,
      useInceptionForNonVoice:
          useInceptionForNonVoice ?? this.useInceptionForNonVoice,
      mercuryAutoNotifications:
          mercuryAutoNotifications ?? this.mercuryAutoNotifications,
      mercuryAutoMemory: mercuryAutoMemory ?? this.mercuryAutoMemory,
      mercurySilentUnlock: mercurySilentUnlock ?? this.mercurySilentUnlock,
      mercuryPopupRecovery: mercuryPopupRecovery ?? this.mercuryPopupRecovery,
      biometricUpiGate: biometricUpiGate ?? this.biometricUpiGate,
      captureActionTimeline:
          captureActionTimeline ?? this.captureActionTimeline,
      pcBridgeUrl: pcBridgeUrl ?? this.pcBridgeUrl,
      pcBridgeToken: pcBridgeToken ?? this.pcBridgeToken,
      wakeWordEnabled: wakeWordEnabled ?? this.wakeWordEnabled,
      wakeWordThreshold: wakeWordThreshold ?? this.wakeWordThreshold,
      tavilyApiKey: tavilyApiKey ?? this.tavilyApiKey,
      mercuryReasoningEffort:
          mercuryReasoningEffort ?? this.mercuryReasoningEffort,
      morningBriefEnabled: morningBriefEnabled ?? this.morningBriefEnabled,
      morningBriefTime: morningBriefTime ?? this.morningBriefTime,
      morningBriefCreatorMode:
          morningBriefCreatorMode ?? this.morningBriefCreatorMode,
      morningBriefIncludePromo:
          morningBriefIncludePromo ?? this.morningBriefIncludePromo,
      notificationHistoryEnabled:
          notificationHistoryEnabled ?? this.notificationHistoryEnabled,
      textProviderId: textProviderId ?? this.textProviderId,
      textProviderModel: textProviderModel ?? this.textProviderModel,
      textProviderBaseUrl: textProviderBaseUrl ?? this.textProviderBaseUrl,
      openAiApiKey: openAiApiKey ?? this.openAiApiKey,
      openRouterApiKey: openRouterApiKey ?? this.openRouterApiKey,
      customProviderApiKey: customProviderApiKey ?? this.customProviderApiKey,
      nvidiaApiKey: nvidiaApiKey ?? this.nvidiaApiKey,
      cloudflareApiKey: cloudflareApiKey ?? this.cloudflareApiKey,
      zAiApiKey: zAiApiKey ?? this.zAiApiKey,
      cloudflareAccountId: cloudflareAccountId ?? this.cloudflareAccountId,
      textProviderModels: textProviderModels ?? this.textProviderModels,
      customProviderFormat: customProviderFormat ?? this.customProviderFormat,
      customProviderBaseUrl:
          customProviderBaseUrl ?? this.customProviderBaseUrl,
      customProviderModel: customProviderModel ?? this.customProviderModel,
      voiceProviderId: voiceProviderId ?? this.voiceProviderId,
      openAiRealtimeModel: openAiRealtimeModel ?? this.openAiRealtimeModel,
      mercuryVoiceModel: mercuryVoiceModel ?? this.mercuryVoiceModel,
    );
  }

  static const List<String> secretKeys = [
    'apiKey',
    'inceptionApiKey',
    'tavilyApiKey',
    'pcBridgeToken',
    'openAiApiKey',
    'openRouterApiKey',
    'customProviderApiKey',
    'nvidiaApiKey',
    'cloudflareApiKey',
    'zAiApiKey',
  ];

  Map<String, String> extractSecrets() => {
    'apiKey': apiKey,
    'inceptionApiKey': inceptionApiKey,
    'tavilyApiKey': tavilyApiKey,
    'pcBridgeToken': pcBridgeToken,
    'openAiApiKey': openAiApiKey,
    'openRouterApiKey': openRouterApiKey,
    'customProviderApiKey': customProviderApiKey,
    'nvidiaApiKey': nvidiaApiKey,
    'cloudflareApiKey': cloudflareApiKey,
    'zAiApiKey': zAiApiKey,
  };

  AgentSettings withSecrets(Map<String, String> secrets) => copyWith(
    apiKey: secrets['apiKey'] ?? apiKey,
    inceptionApiKey: secrets['inceptionApiKey'] ?? inceptionApiKey,
    tavilyApiKey: secrets['tavilyApiKey'] ?? tavilyApiKey,
    pcBridgeToken: secrets['pcBridgeToken'] ?? pcBridgeToken,
    openAiApiKey: secrets['openAiApiKey'] ?? openAiApiKey,
    openRouterApiKey: secrets['openRouterApiKey'] ?? openRouterApiKey,
    customProviderApiKey:
        secrets['customProviderApiKey'] ?? customProviderApiKey,
    nvidiaApiKey: secrets['nvidiaApiKey'] ?? nvidiaApiKey,
    cloudflareApiKey: secrets['cloudflareApiKey'] ?? cloudflareApiKey,
    zAiApiKey: secrets['zAiApiKey'] ?? zAiApiKey,
  );

  Map<String, dynamic> toPublicJson() => {
    ...toJson(),
    'apiKey': '',
    'inceptionApiKey': '',
    'tavilyApiKey': '',
    'pcBridgeToken': '',
    'openAiApiKey': '',
    'openRouterApiKey': '',
    'customProviderApiKey': '',
    'nvidiaApiKey': '',
    'cloudflareApiKey': '',
    'zAiApiKey': '',
  };

  Map<String, dynamic> toJson() => {
    'apiKey': apiKey,
    'modelId': modelId,
    'voiceName': voiceName,
    'languageMode': languageMode,
    'sendScreenshots': sendScreenshots,
    'showFloatingOverlay': showFloatingOverlay,
    'speakerphone': speakerphone,
    'confirmSensitiveActions': confirmSensitiveActions,
    'safetyMode': safetyMode.name,
    'confirmSendMessages': confirmSendMessages,
    'confirmDeleteActions': confirmDeleteActions,
    'confirmSettingsChanges': confirmSettingsChanges,
    'keepAliveInBackground': keepAliveInBackground,
    'continuousScreenStream': continuousScreenStream,
    'inceptionApiKey': inceptionApiKey,
    'inceptionModelId': inceptionModelId,
    'useInceptionForNonVoice': useInceptionForNonVoice,
    'mercuryAutoNotifications': mercuryAutoNotifications,
    'mercuryAutoMemory': mercuryAutoMemory,
    'mercurySilentUnlock': mercurySilentUnlock,
    'mercuryPopupRecovery': mercuryPopupRecovery,
    'biometricUpiGate': biometricUpiGate,
    'captureActionTimeline': captureActionTimeline,
    'pcBridgeUrl': pcBridgeUrl,
    'pcBridgeToken': pcBridgeToken,
    'wakeWordEnabled': wakeWordEnabled,
    'wakeWordThreshold': wakeWordThreshold,
    'tavilyApiKey': tavilyApiKey,
    'mercuryReasoningEffort': mercuryReasoningEffort,
    'morningBriefEnabled': morningBriefEnabled,
    'morningBriefTime': morningBriefTime,
    'morningBriefCreatorMode': morningBriefCreatorMode,
    'morningBriefIncludePromo': morningBriefIncludePromo,
    'notificationHistoryEnabled': notificationHistoryEnabled,
    'textProviderId': textProviderId,
    'textProviderModel': textProviderModel,
    'textProviderBaseUrl': textProviderBaseUrl,
    'openAiApiKey': openAiApiKey,
    'openRouterApiKey': openRouterApiKey,
    'customProviderApiKey': customProviderApiKey,
    'nvidiaApiKey': nvidiaApiKey,
    'cloudflareApiKey': cloudflareApiKey,
    'zAiApiKey': zAiApiKey,
    'cloudflareAccountId': cloudflareAccountId,
    'textProviderModels': textProviderModels,
    'customProviderFormat': customProviderFormat,
    'customProviderBaseUrl': customProviderBaseUrl,
    'customProviderModel': customProviderModel,
    'voiceProviderId': voiceProviderId,
    'openAiRealtimeModel': openAiRealtimeModel,
    'mercuryVoiceModel': mercuryVoiceModel,
  };

  factory AgentSettings.fromJsonString(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return AgentSettings(
      apiKey: (map['apiKey'] as String?) ?? '',
      modelId: (map['modelId'] as String?) ?? 'gemini-4-live',
      voiceName: (map['voiceName'] as String?) ?? 'Aoede',
      languageMode:
          (map['languageMode'] as String?) ?? 'Hinglish (Hindi + English)',
      sendScreenshots: (map['sendScreenshots'] as bool?) ?? true,
      showFloatingOverlay: (map['showFloatingOverlay'] as bool?) ?? true,
      speakerphone: (map['speakerphone'] as bool?) ?? true,
      confirmSensitiveActions:
          (map['confirmSensitiveActions'] as bool?) ?? true,
      // Migrate the old single confirm toggle: off meant "ask less",
      // which maps to Balanced; on (or absent) maps to Safe.
      safetyMode: map['safetyMode'] != null
          ? SafetyMode.fromName(map['safetyMode'] as String?)
          : ((map['confirmSensitiveActions'] as bool?) ?? true)
          ? SafetyMode.safe
          : SafetyMode.balanced,
      confirmSendMessages: (map['confirmSendMessages'] as bool?) ?? true,
      confirmDeleteActions: (map['confirmDeleteActions'] as bool?) ?? true,
      confirmSettingsChanges: (map['confirmSettingsChanges'] as bool?) ?? true,
      keepAliveInBackground: (map['keepAliveInBackground'] as bool?) ?? true,
      continuousScreenStream: (map['continuousScreenStream'] as bool?) ?? false,
      inceptionApiKey: (map['inceptionApiKey'] as String?) ?? '',
      inceptionModelId: (map['inceptionModelId'] as String?) ?? 'mercury-3',
      useInceptionForNonVoice:
          (map['useInceptionForNonVoice'] as bool?) ?? true,
      mercuryAutoNotifications:
          (map['mercuryAutoNotifications'] as bool?) ?? true,
      mercuryAutoMemory: (map['mercuryAutoMemory'] as bool?) ?? true,
      mercurySilentUnlock: (map['mercurySilentUnlock'] as bool?) ?? true,
      mercuryPopupRecovery: (map['mercuryPopupRecovery'] as bool?) ?? true,
      biometricUpiGate: (map['biometricUpiGate'] as bool?) ?? true,
      captureActionTimeline: (map['captureActionTimeline'] as bool?) ?? true,
      pcBridgeUrl: (map['pcBridgeUrl'] as String?) ?? '',
      pcBridgeToken: (map['pcBridgeToken'] as String?) ?? '',
      wakeWordEnabled: (map['wakeWordEnabled'] as bool?) ?? true,
      wakeWordThreshold:
          ((map['wakeWordThreshold'] as num?)?.toDouble()) ?? 0.40,
      tavilyApiKey: (map['tavilyApiKey'] as String?) ?? '',
      mercuryReasoningEffort:
          (map['mercuryReasoningEffort'] as String?) ?? 'high',
      morningBriefEnabled: (map['morningBriefEnabled'] as bool?) ?? true,
      morningBriefTime: (map['morningBriefTime'] as String?) ?? '08:00',
      morningBriefCreatorMode:
          (map['morningBriefCreatorMode'] as bool?) ?? true,
      morningBriefIncludePromo:
          (map['morningBriefIncludePromo'] as bool?) ?? false,
      notificationHistoryEnabled:
          (map['notificationHistoryEnabled'] as bool?) ?? true,
      // Absent in pre-multi-provider saves: defaults keep Mercury text
      // brain and every existing key exactly as before.
      textProviderId: (map['textProviderId'] as String?) ?? 'inception',
      textProviderModel: (map['textProviderModel'] as String?) ?? '',
      textProviderBaseUrl: (map['textProviderBaseUrl'] as String?) ?? '',
      openAiApiKey: (map['openAiApiKey'] as String?) ?? '',
      openRouterApiKey: (map['openRouterApiKey'] as String?) ?? '',
      customProviderApiKey: (map['customProviderApiKey'] as String?) ?? '',
      nvidiaApiKey: (map['nvidiaApiKey'] as String?) ?? '',
      cloudflareApiKey: (map['cloudflareApiKey'] as String?) ?? '',
      zAiApiKey: (map['zAiApiKey'] as String?) ?? '',
      cloudflareAccountId: (map['cloudflareAccountId'] as String?) ?? '',
      textProviderModels: _stringMap(map['textProviderModels']),
      customProviderFormat:
          (map['customProviderFormat'] as String?) ?? 'openai',
      // Legacy custom saves kept base/model in the generic fields.
      customProviderBaseUrl:
          (map['customProviderBaseUrl'] as String?) ??
          ((map['textProviderId'] as String?) == 'custom'
              ? ((map['textProviderBaseUrl'] as String?) ?? '')
              : ''),
      customProviderModel:
          (map['customProviderModel'] as String?) ??
          ((map['textProviderId'] as String?) == 'custom'
              ? ((map['textProviderModel'] as String?) ?? '')
              : ''),
      voiceProviderId: (map['voiceProviderId'] as String?) ?? 'gemini',
      openAiRealtimeModel:
          (map['openAiRealtimeModel'] as String?) ?? 'gpt-realtime-2.1',
      mercuryVoiceModel:
          (map['mercuryVoiceModel'] as String?) ?? 'mercury-voice',
    );
  }

  static Map<String, String> _stringMap(dynamic raw) {
    if (raw is! Map) return const {};
    return {
      for (final e in raw.entries) e.key.toString(): e.value?.toString() ?? '',
    };
  }
}
