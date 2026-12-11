/// Macro Recorder + Skills (Update 4).
///
/// "Ek baar sikha do, Rose hamesha yaad rakhegi": a macro is a named,
/// ordered list of steps the user recorded once (guided builder or live
/// click capture) and can replay by voice/text trigger, online or
/// offline. Steps are element-based (visible text / content description /
/// view-id) so a macro recorded on one phone replays on another;
/// normalized coordinates are only a last-resort fallback.
///
/// Pure Dart: model, validation, safety classification (reusing
/// [ActionSafety]), trigger matching, skill export/import and the replay
/// engine all live here and are unit tested without Flutter. Execution
/// itself is injected by the controller and goes through ToolExecutor,
/// so confirm/blocked tiers and the biometric gate apply to macros
/// exactly as they do to model tool calls.
library;

import 'dart:async';
import 'dart:convert';

import 'action_safety.dart';
import 'offline_hinglish.dart';

enum MacroStepType {
  openApp,
  tapElement,
  typeText,
  scroll,
  swipe,
  wait,
  pressBack,
  pressHome,
  openSettings,
  speak,
  morningBrief,
  torch,
  volume,
  ringer,
  brightness,
  useCredential;

  static MacroStepType fromName(String? name) => MacroStepType.values
      .firstWhere((t) => t.name == name, orElse: () => MacroStepType.wait);

  String get label => switch (this) {
    MacroStepType.openApp => 'App kholo',
    MacroStepType.tapElement => 'Tap karo',
    MacroStepType.typeText => 'Text likho',
    MacroStepType.scroll => 'Scroll karo',
    MacroStepType.swipe => 'Swipe karo',
    MacroStepType.wait => 'Ruko',
    MacroStepType.pressBack => 'Back dabao',
    MacroStepType.pressHome => 'Home jao',
    MacroStepType.openSettings => 'Settings kholo',
    MacroStepType.speak => 'Rose bole',
    MacroStepType.morningBrief => 'Morning brief sunao',
    MacroStepType.torch => 'Torch',
    MacroStepType.volume => 'Volume',
    MacroStepType.ringer => 'Ringer mode',
    MacroStepType.brightness => 'Brightness',
    MacroStepType.useCredential => 'Saved login bharo',
  };
}

class MacroStep {
  final MacroStepType type;

  /// openApp: app name or package.
  final String app;

  /// tapElement/typeText: visible text or content description to match.
  final String query;

  /// tapElement: view-id (short or full) captured by the recorder.
  final String resourceId;

  /// Package the step was recorded in (context + safety classification).
  final String packageName;

  /// typeText text / speak text.
  final String text;
  final bool submit;

  /// scroll/swipe direction: down/up/left/right.
  final String direction;
  final double distance;

  /// wait seconds.
  final double seconds;

  /// openSettings section.
  final String section;

  /// torch on/off.
  final bool enabled;

  /// volume/brightness percent (null = direction-based volume).
  final int? percent;

  /// ringer mode: normal/vibrate/silent.
  final String mode;

  /// useCredential: locker entry id ONLY (never the secret) + field.
  final String credentialId;
  final String credentialField;

  /// Last-resort tap fallback, normalized 0..1 of screen size, captured
  /// only when no element identity was available. Scaled at replay.
  final double? xRatio;
  final double? yRatio;

  const MacroStep({
    required this.type,
    this.app = '',
    this.query = '',
    this.resourceId = '',
    this.packageName = '',
    this.text = '',
    this.submit = false,
    this.direction = 'down',
    this.distance = 0.55,
    this.seconds = 1,
    this.section = 'general',
    this.enabled = true,
    this.percent,
    this.mode = 'normal',
    this.xRatio,
    this.yRatio,
    this.credentialId = '',
    this.credentialField = 'password',
  });

  factory MacroStep.openApp(String app) =>
      MacroStep(type: MacroStepType.openApp, app: app);
  factory MacroStep.tap(
    String query, {
    String resourceId = '',
    String packageName = '',
  }) => MacroStep(
    type: MacroStepType.tapElement,
    query: query,
    resourceId: resourceId,
    packageName: packageName,
  );
  factory MacroStep.speak(String text) =>
      MacroStep(type: MacroStepType.speak, text: text);
  factory MacroStep.waitSeconds(double seconds) =>
      MacroStep(type: MacroStepType.wait, seconds: seconds);

  /// The ToolExecutor tool this step runs as, or null for steps the
  /// replay engine handles itself (wait/speak/morning brief).
  (String, Map<String, dynamic>)? toolCall() {
    switch (type) {
      case MacroStepType.openApp:
        return ('open_app', {'app': app});
      case MacroStepType.tapElement:
        return (
          'tap_element',
          {
            if (query.isNotEmpty) 'query': query,
            if (query.isEmpty && resourceId.isNotEmpty) 'query': resourceId,
          },
        );
      case MacroStepType.typeText:
        return (
          'type_text',
          {
            'text': text,
            if (query.isNotEmpty) 'query': query,
            'submit': submit,
          },
        );
      case MacroStepType.scroll:
        return (
          'scroll_screen',
          {'direction': direction, 'distance': distance},
        );
      case MacroStepType.swipe:
        // Cardinal swipe as fractions; bridge takes pixels, controller
        // scales using screen size before dispatch (see args marker).
        return (
          'swipe_coordinates',
          {'direction': direction, 'distance': distance, '_fractional': true},
        );
      case MacroStepType.pressBack:
        return ('press_system_key', {'key': 'back'});
      case MacroStepType.pressHome:
        return ('press_system_key', {'key': 'home'});
      case MacroStepType.openSettings:
        return ('open_system_settings', {'section': section});
      case MacroStepType.torch:
        return ('set_flashlight', {'enabled': enabled});
      case MacroStepType.volume:
        return (
          'control_volume',
          {
            'stream': 'media',
            if (percent != null) 'percent': percent,
            if (percent == null) 'direction': direction,
          },
        );
      case MacroStepType.ringer:
        return ('set_ringer_mode', {'mode': mode});
      case MacroStepType.brightness:
        return ('set_brightness', {'percent': percent ?? 50});
      case MacroStepType.useCredential:
        // Entry id only; native vault fills the secret. Confirm card
        // still applies at replay (executor never pre-approves this).
        return (
          'use_credential',
          {'entryId': credentialId, 'field': credentialField},
        );
      case MacroStepType.wait:
      case MacroStepType.speak:
      case MacroStepType.morningBrief:
        return null;
    }
  }

  SafetyDecision safety() {
    final call = toolCall();
    if (call == null) {
      return SafetyDecision(
        toolName: type.name,
        tier: ActionTier.safe,
        reason: 'Local step (wait/speak/brief).',
        summary: describe(),
      );
    }
    return ActionSafety.classify(call.$1, call.$2, currentPackage: packageName);
  }

  String describe() {
    switch (type) {
      case MacroStepType.openApp:
        return '$app kholo';
      case MacroStepType.tapElement:
        final target = query.isNotEmpty ? query : resourceId;
        return target.isEmpty
            ? 'Screen par tap karo'
            : '"$target" par tap karo';
      case MacroStepType.typeText:
        return submit ? '"$text" likh kar bhej do' : '"$text" likho';
      case MacroStepType.scroll:
        return '$direction scroll karo';
      case MacroStepType.swipe:
        return '$direction swipe karo';
      case MacroStepType.wait:
        return '${seconds.toStringAsFixed(seconds % 1 == 0 ? 0 : 1)} second ruko';
      case MacroStepType.pressBack:
        return 'Back dabao';
      case MacroStepType.pressHome:
        return 'Home screen par jao';
      case MacroStepType.openSettings:
        return '$section settings kholo';
      case MacroStepType.speak:
        return 'Rose bole: "$text"';
      case MacroStepType.morningBrief:
        return 'Morning brief sunao';
      case MacroStepType.torch:
        return enabled ? 'Torch jalao' : 'Torch band karo';
      case MacroStepType.volume:
        return percent != null
            ? 'Volume $percent percent karo'
            : 'Volume $direction karo';
      case MacroStepType.ringer:
        return 'Ringer $mode karo';
      case MacroStepType.brightness:
        return 'Brightness ${percent ?? 50} percent karo';
      case MacroStepType.useCredential:
        return 'Saved login ka $credentialField bharo (confirm lagega)';
    }
  }

  List<String> validate() {
    final errors = <String>[];
    switch (type) {
      case MacroStepType.openApp:
        if (app.trim().isEmpty) errors.add('App ka naam khali hai.');
      case MacroStepType.tapElement:
        if (query.trim().isEmpty &&
            resourceId.trim().isEmpty &&
            xRatio == null) {
          errors.add('Tap step me element ka naam/id chahiye.');
        }
      case MacroStepType.typeText:
        if (text.isEmpty) errors.add('Likha jaane wala text khali hai.');
        if (text.length > 500) errors.add('Text bahut lamba hai (max 500).');
      case MacroStepType.speak:
        if (text.trim().isEmpty) errors.add('Bolne wala text khali hai.');
        if (text.length > 300) errors.add('Bolne wala text bahut lamba hai.');
      case MacroStepType.wait:
        if (seconds <= 0 || seconds > 30) {
          errors.add('Wait 1–30 second ke beech hona chahiye.');
        }
      case MacroStepType.scroll:
      case MacroStepType.swipe:
        if (!{'down', 'up', 'left', 'right'}.contains(direction)) {
          errors.add('Direction galat hai: $direction');
        }
      case MacroStepType.useCredential:
        if (!{'username', 'password', 'totp'}.contains(credentialField)) {
          errors.add('Credential field galat hai: $credentialField');
        }
      case MacroStepType.ringer:
        if (!{'normal', 'vibrate', 'silent'}.contains(mode)) {
          errors.add('Ringer mode galat hai: $mode');
        }
      default:
        break;
    }
    if (xRatio != null && (xRatio! < 0 || xRatio! > 1)) {
      errors.add('Tap position screen ke bahar hai.');
    }
    if (yRatio != null && (yRatio! < 0 || yRatio! > 1)) {
      errors.add('Tap position screen ke bahar hai.');
    }
    return errors;
  }

  Map<String, dynamic> toJson() => {
    'type': type.name,
    if (app.isNotEmpty) 'app': app,
    if (query.isNotEmpty) 'query': query,
    if (resourceId.isNotEmpty) 'resourceId': resourceId,
    if (packageName.isNotEmpty) 'packageName': packageName,
    if (text.isNotEmpty) 'text': text,
    if (submit) 'submit': true,
    if (type == MacroStepType.scroll ||
        type == MacroStepType.swipe ||
        (type == MacroStepType.volume && percent == null))
      'direction': direction,
    if (type == MacroStepType.scroll || type == MacroStepType.swipe)
      'distance': distance,
    if (type == MacroStepType.wait) 'seconds': seconds,
    if (type == MacroStepType.openSettings) 'section': section,
    if (type == MacroStepType.torch) 'enabled': enabled,
    if (percent != null) 'percent': percent,
    if (type == MacroStepType.ringer) 'mode': mode,
    if (type == MacroStepType.useCredential) 'credentialId': credentialId,
    if (type == MacroStepType.useCredential)
      'credentialField': credentialField,
    if (xRatio != null) 'xRatio': xRatio,
    if (yRatio != null) 'yRatio': yRatio,
  };

  factory MacroStep.fromJson(Map<String, dynamic> json) {
    double? asDouble(Object? v) =>
        v is num ? v.toDouble() : double.tryParse('${v ?? ''}');
    return MacroStep(
      type: MacroStepType.fromName(json['type']?.toString()),
      app: json['app']?.toString() ?? '',
      query: json['query']?.toString() ?? '',
      resourceId: json['resourceId']?.toString() ?? '',
      packageName: json['packageName']?.toString() ?? '',
      text: json['text']?.toString() ?? '',
      submit: json['submit'] == true,
      direction: json['direction']?.toString() ?? 'down',
      distance: asDouble(json['distance']) ?? 0.55,
      seconds: asDouble(json['seconds']) ?? 1,
      section: json['section']?.toString() ?? 'general',
      enabled: json['enabled'] != false,
      percent: json['percent'] is num
          ? (json['percent'] as num).round()
          : int.tryParse('${json['percent'] ?? ''}'),
      mode: json['mode']?.toString() ?? 'normal',
      xRatio: asDouble(json['xRatio']),
      yRatio: asDouble(json['yRatio']),
      credentialId: json['credentialId']?.toString() ?? '',
      credentialField: json['credentialField']?.toString() ?? 'password',
    );
  }
}

class RoseMacro {
  final String id;
  final String name;
  final List<String> triggerPhrases;
  final List<MacroStep> steps;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int runCount;
  final DateTime? lastRunAt;
  final bool isSample;

  const RoseMacro({
    required this.id,
    required this.name,
    required this.triggerPhrases,
    required this.steps,
    required this.createdAt,
    required this.updatedAt,
    this.runCount = 0,
    this.lastRunAt,
    this.isSample = false,
  });

  static const int maxSteps = 50;
  static const int maxMacros = 50;

  /// Worst tier among steps: blocked > confirm > safe.
  ActionTier get tier {
    var worst = ActionTier.safe;
    for (final step in steps) {
      final t = step.safety().tier;
      if (t == ActionTier.blocked) return ActionTier.blocked;
      if (t == ActionTier.confirm) worst = ActionTier.confirm;
    }
    return worst;
  }

  List<MacroStep> get blockedSteps =>
      steps.where((s) => s.safety().tier == ActionTier.blocked).toList();
  List<MacroStep> get confirmSteps =>
      steps.where((s) => s.safety().tier == ActionTier.confirm).toList();

  /// All phrases that can trigger this macro (name is implicit).
  List<String> get allTriggers => [name, ...triggerPhrases];

  String previewText() {
    final lines = <String>['"$name" macro — ${steps.length} steps:'];
    for (var i = 0; i < steps.length; i++) {
      final tier = steps[i].safety().tier;
      final mark = switch (tier) {
        ActionTier.safe => '',
        ActionTier.confirm => ' (confirm lagega)',
        ActionTier.blocked => ' (BLOCKED — nahi chalega)',
      };
      lines.add('${i + 1}. ${steps[i].describe()}$mark');
    }
    return lines.join('\n');
  }

  List<String> validate({bool forImport = false}) {
    final errors = <String>[];
    if (name.trim().isEmpty) errors.add('Macro ka naam khali hai.');
    if (name.trim().length > 60) errors.add('Naam bahut lamba hai (max 60).');
    if (steps.isEmpty) errors.add('Macro me kam se kam ek step chahiye.');
    if (steps.length > maxSteps) {
      errors.add('Bahut zyada steps hain (max $maxSteps).');
    }
    for (var i = 0; i < steps.length; i++) {
      for (final e in steps[i].validate()) {
        errors.add('Step ${i + 1}: $e');
      }
    }
    if (forImport && blockedSteps.isNotEmpty) {
      errors.add(
        'Is skill me blocked step hai (${blockedSteps.first.describe()}) — '
        'Rose payment/OTP wale steps import nahi karti.',
      );
    }
    return errors;
  }

  RoseMacro copyWith({
    String? id,
    String? name,
    List<String>? triggerPhrases,
    List<MacroStep>? steps,
    DateTime? updatedAt,
    int? runCount,
    DateTime? lastRunAt,
    bool? isSample,
  }) => RoseMacro(
    id: id ?? this.id,
    name: name ?? this.name,
    triggerPhrases: triggerPhrases ?? this.triggerPhrases,
    steps: steps ?? this.steps,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
    runCount: runCount ?? this.runCount,
    lastRunAt: lastRunAt ?? this.lastRunAt,
    isSample: isSample ?? this.isSample,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'triggerPhrases': triggerPhrases,
    'steps': steps.map((s) => s.toJson()).toList(),
    'createdAt': createdAt.toIso8601String(),
    'updatedAt': updatedAt.toIso8601String(),
    'runCount': runCount,
    if (lastRunAt != null) 'lastRunAt': lastRunAt!.toIso8601String(),
    if (isSample) 'isSample': true,
  };

  factory RoseMacro.fromJson(Map<String, dynamic> json) {
    DateTime parseDate(Object? v) =>
        DateTime.tryParse('${v ?? ''}') ?? DateTime.now();
    final rawSteps = json['steps'];
    return RoseMacro(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      triggerPhrases: ((json['triggerPhrases'] as List?) ?? const [])
          .map((e) => e.toString())
          .where((e) => e.trim().isNotEmpty)
          .toList(),
      steps: rawSteps is List
          ? rawSteps
                .whereType<Map>()
                .map((s) => MacroStep.fromJson(Map<String, dynamic>.from(s)))
                .toList()
          : const [],
      createdAt: parseDate(json['createdAt']),
      updatedAt: parseDate(json['updatedAt']),
      runCount: json['runCount'] is num ? (json['runCount'] as num).round() : 0,
      lastRunAt: json['lastRunAt'] == null
          ? null
          : DateTime.tryParse(json['lastRunAt'].toString()),
      isSample: json['isSample'] == true,
    );
  }

  /// Shareable skill JSON (pretty-printed for WhatsApp/notes sharing).
  String exportSkill() => const JsonEncoder.withIndent('  ').convert({
    'roseSkill': 1,
    'app': 'Rose Android',
    'exportedAt': DateTime.now().toIso8601String(),
    'macro': {
      'name': name,
      'triggerPhrases': triggerPhrases,
      'steps': steps.map((s) => s.toJson()).toList(),
    },
  });

  /// Parse an imported skill. Throws [FormatException] with a Hinglish
  /// message on malformed/blocked input. Imported macros get a fresh id
  /// and zeroed stats; they never auto-run.
  static RoseMacro importSkill(String raw, {required String newId}) {
    Object? decoded;
    try {
      decoded = jsonDecode(raw.trim());
    } catch (_) {
      throw const FormatException(
        'Ye valid skill JSON nahi hai. Poora export kiya hua text paste karo.',
      );
    }
    if (decoded is! Map) {
      throw const FormatException('Skill format samajh nahi aaya.');
    }
    final map = Map<String, dynamic>.from(decoded);
    final inner = map['macro'] is Map
        ? Map<String, dynamic>.from(map['macro'] as Map)
        : map;
    if (inner['steps'] is! List) {
      throw const FormatException('Skill me steps nahi mile.');
    }
    final now = DateTime.now();
    final macro = RoseMacro.fromJson({
      ...inner,
      'id': newId,
      'createdAt': now.toIso8601String(),
      'updatedAt': now.toIso8601String(),
      'runCount': 0,
      'isSample': false,
    });
    final errors = macro.validate(forImport: true);
    if (errors.isNotEmpty) {
      throw FormatException(errors.join('\n'));
    }
    return macro;
  }

  /// Built-in sample skills: safe, useful, demo-friendly, deletable.
  static List<RoseMacro> sampleSkills(DateTime now) => [
    RoseMacro(
      id: 'sample-video-mode',
      name: 'Video mode',
      triggerPhrases: ['mera video mode', 'video mode on karo'],
      isSample: true,
      createdAt: now,
      updatedAt: now,
      steps: [
        const MacroStep(type: MacroStepType.ringer, mode: 'vibrate'),
        const MacroStep(type: MacroStepType.brightness, percent: 80),
        MacroStep.openApp('YouTube'),
        MacroStep.speak(
          'Video mode on hai — phone vibrate par, YouTube khul gaya.',
        ),
      ],
    ),
    RoseMacro(
      id: 'sample-subah-mode',
      name: 'Subah mode',
      triggerPhrases: ['subah mode', 'good morning rose'],
      isSample: true,
      createdAt: now,
      updatedAt: now,
      steps: const [
        MacroStep(type: MacroStepType.torch, enabled: false),
        MacroStep(type: MacroStepType.ringer, mode: 'normal'),
        MacroStep(type: MacroStepType.morningBrief),
      ],
    ),
    RoseMacro(
      id: 'sample-creator-check',
      name: 'Creator check',
      triggerPhrases: ['creator check', 'channel check karo'],
      isSample: true,
      createdAt: now,
      updatedAt: now,
      steps: [
        MacroStep.openApp('YouTube'),
        MacroStep.waitSeconds(2),
        MacroStep.openApp('Fiverr'),
        MacroStep.speak(
          'YouTube aur Fiverr dono check kar liye — kuch important ho to morning brief me milega.',
        ),
      ],
    ),
  ];
}

/// Result of matching a spoken/typed phrase against macro triggers.
class MacroTriggerMatch {
  final RoseMacro? macro;

  /// Non-empty when two macros match equally well: ask which one.
  final List<RoseMacro> ambiguous;
  final String matchedPhrase;

  const MacroTriggerMatch({
    this.macro,
    this.ambiguous = const [],
    this.matchedPhrase = '',
  });

  bool get found => macro != null;
  bool get isAmbiguous => ambiguous.length > 1;
}

class MacroTriggerMatcher {
  /// Exact trigger phrase wins over generic intents. The longest matching
  /// trigger wins; a tie between different macros is ambiguous.
  static MacroTriggerMatch match(String input, List<RoseMacro> macros) {
    final text = _clean(input);
    if (text.isEmpty || macros.isEmpty) return const MacroTriggerMatch();
    var bestLength = 0;
    final best = <RoseMacro, String>{};
    for (final macro in macros) {
      for (final trigger in macro.allTriggers) {
        final t = _clean(trigger);
        if (t.isEmpty) continue;
        final hit = text == t || ' $text '.contains(' $t ');
        if (!hit) continue;
        if (t.length > bestLength) {
          bestLength = t.length;
          best
            ..clear()
            ..[macro] = trigger;
        } else if (t.length == bestLength) {
          best[macro] = trigger;
        }
      }
    }
    if (best.isEmpty) return const MacroTriggerMatch();
    if (best.length > 1) {
      return MacroTriggerMatch(ambiguous: best.keys.toList());
    }
    final entry = best.entries.single;
    return MacroTriggerMatch(macro: entry.key, matchedPhrase: entry.value);
  }

  /// "macro chalao video mode" / "video mode macro chalao" style query:
  /// strips command words and matches the remainder against names.
  static MacroTriggerMatch matchRunCommand(
    String input,
    List<RoseMacro> macros,
  ) {
    final text = _clean(input);
    final stripped = text
        .replaceAll(
          RegExp(r'\b(macro|skill|chalao|chala|run|karo|kar|do|please|rose)\b'),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (stripped.isEmpty) return const MacroTriggerMatch();
    return match(stripped, macros);
  }

  static bool isListCommand(String input) {
    final text = _clean(input);
    return text.contains('mere macros') ||
        text.contains('macro batao') ||
        text.contains('macros batao') ||
        text.contains('macro list') ||
        text.contains('skills batao') ||
        text.contains('mere skills');
  }

  static bool isRunCommand(String input) {
    final text = _clean(input);
    return (text.contains('macro') || text.contains('skill')) &&
        (text.contains('chalao') ||
            text.contains('chala') ||
            text.contains('run'));
  }

  static String _clean(String input) {
    var s = OfflineHinglishParser.normalize(input);
    s = s.replaceAll(RegExp(r'\b(rose|please|kripya)\b'), ' ');
    return s.replaceAll(RegExp(r'\s+'), ' ').trim();
  }
}

/// Encode/decode the persisted macro list (SharedPreferences string).
class MacroStore {
  static String encode(List<RoseMacro> macros) => jsonEncode(
    macros.take(RoseMacro.maxMacros).map((m) => m.toJson()).toList(),
  );

  static List<RoseMacro> decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => RoseMacro.fromJson(Map<String, dynamic>.from(m)))
          .where((m) => m.id.isNotEmpty && m.steps.isNotEmpty)
          .take(RoseMacro.maxMacros)
          .toList();
    } catch (_) {
      return const [];
    }
  }
}

class MacroCancelToken {
  bool _cancelled = false;
  bool get isCancelled => _cancelled;
  void cancel() => _cancelled = true;
}

class MacroRunResult {
  final bool ok;
  final bool cancelled;
  final bool denied;
  final int completedSteps;
  final int? failedStepIndex;
  final String message;

  const MacroRunResult({
    required this.ok,
    this.cancelled = false,
    this.denied = false,
    required this.completedSteps,
    this.failedStepIndex,
    required this.message,
  });

  Map<String, dynamic> toJson() => {
    'ok': ok,
    'cancelled': cancelled,
    'denied': denied,
    'completedSteps': completedSteps,
    if (failedStepIndex != null) 'failedStep': failedStepIndex! + 1,
    'message': message,
  };
}

/// Executes one step; returns a ToolExecutor-style result map.
typedef MacroStepExecutor = Future<Map<String, dynamic>> Function(
  MacroStep step,
  int index,
);

/// Asks the user once before a macro with confirm-tier steps runs.
typedef MacroConfirmHandler = Future<bool> Function(
  RoseMacro macro,
  SafetyDecision decision,
);

typedef MacroProgressHandler = void Function(
  int index,
  int total,
  MacroStep step,
);

class MacroReplayEngine {
  final MacroStepExecutor executeStep;
  final MacroConfirmHandler? onConfirm;
  final SafetyPreferences safetyPreferences;
  final Duration stepTimeout;
  final Future<void> Function(Duration) delay;

  MacroReplayEngine({
    required this.executeStep,
    this.onConfirm,
    this.safetyPreferences = const SafetyPreferences(),
    this.stepTimeout = const Duration(seconds: 25),
    Future<void> Function(Duration)? delay,
  }) : delay = delay ?? ((d) => Future.delayed(d));

  /// Dry-run preview: steps + safety, nothing executed.
  String preview(RoseMacro macro) => macro.previewText();

  Future<MacroRunResult> run(
    RoseMacro macro, {
    MacroCancelToken? cancelToken,
    MacroProgressHandler? onProgress,
  }) async {
    final errors = macro.validate();
    if (errors.isNotEmpty) {
      return MacroRunResult(
        ok: false,
        completedSteps: 0,
        message: 'Macro chal nahi sakta: ${errors.first}',
      );
    }
    if (macro.blockedSteps.isNotEmpty) {
      return MacroRunResult(
        ok: false,
        completedSteps: 0,
        message:
            'Ye macro nahi chala sakti — isme blocked step hai: '
            '${macro.blockedSteps.first.describe()}. Payment/OTP wale '
            'steps aapko khud karne honge.',
      );
    }

    // One confirm for the whole macro when any step is confirm-tier and
    // the user's Safety Mode requires asking.
    final confirmSteps = macro.confirmSteps;
    if (confirmSteps.isNotEmpty) {
      final decision = SafetyDecision(
        toolName: 'run_macro',
        tier: ActionTier.confirm,
        reason: 'Macro me confirm-tier step hai.',
        summary:
            'Macro "${macro.name}" chalau? Isme ye sensitive step hai: '
            '${confirmSteps.map((s) => s.describe()).join(', ')}',
        category: SafetyCategory.send,
      );
      if (decision.needsConfirmation(safetyPreferences)) {
        final allowed = onConfirm == null
            ? false
            : await onConfirm!(macro, decision);
        if (!allowed) {
          return MacroRunResult(
            ok: false,
            denied: true,
            completedSteps: 0,
            message: 'Theek hai, macro nahi chalaya.',
          );
        }
      }
    }

    var completed = 0;
    for (var i = 0; i < macro.steps.length; i++) {
      if (cancelToken?.isCancelled == true) {
        return MacroRunResult(
          ok: false,
          cancelled: true,
          completedSteps: completed,
          message:
              'Macro rok diya — $completed/${macro.steps.length} steps hue the.',
        );
      }
      final step = macro.steps[i];
      onProgress?.call(i, macro.steps.length, step);

      Map<String, dynamic> result;
      if (step.type == MacroStepType.wait) {
        await delay(Duration(milliseconds: (step.seconds * 1000).round()));
        result = {'ok': true};
      } else {
        result = await _runStepWithRetry(step, i);
      }

      if (result['ok'] != true) {
        final error = result['error']?.toString() ?? '';
        return MacroRunResult(
          ok: false,
          completedSteps: completed,
          failedStepIndex: i,
          message:
              'Step ${i + 1} par ruk gayi: ${step.describe()} nahi ho paya'
              '${error.isEmpty ? '' : ' ($error)'}. '
              'Baaki steps nahi chalaye.',
        );
      }
      completed++;
      // Small settle gap so the next element exists on screen.
      if (i + 1 < macro.steps.length && step.type != MacroStepType.wait) {
        await delay(const Duration(milliseconds: 450));
      }
    }

    return MacroRunResult(
      ok: true,
      completedSteps: completed,
      message:
          '"${macro.name}" macro ho gaya — saare $completed steps complete.',
    );
  }

  Future<Map<String, dynamic>> _runStepWithRetry(
    MacroStep step,
    int index,
  ) async {
    Map<String, dynamic> last = {'ok': false, 'error': 'unknown'};
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        last = await executeStep(step, index).timeout(stepTimeout);
      } on TimeoutException {
        last = {'ok': false, 'error': 'time out ho gaya'};
      } catch (e) {
        last = {'ok': false, 'error': e.toString()};
      }
      if (last['ok'] == true) return last;
      // Safety outcomes are final: never retry a denial/block.
      if (last['safetyOutcome'] == 'denied' ||
          last['safetyOutcome'] == 'blocked' ||
          last['blockedByBiometric'] == true) {
        return last;
      }
      if (attempt == 0) {
        await delay(const Duration(milliseconds: 700));
      }
    }
    return last;
  }
}
