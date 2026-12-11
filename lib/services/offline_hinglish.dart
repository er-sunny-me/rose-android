/// Offline Hinglish command parser (Update 3).
///
/// Pure Dart, no model call, no network: turns a spoken/typed Hinglish or
/// Hindi command (Roman or Devanagari) into an intent + slots, and where
/// possible into an existing ToolExecutor tool call so the safety tiers
/// (confirm card for calls, banking-app gate, blocked tier) apply offline
/// exactly as they do online.
///
/// Speech recognition itself is the phone's built-in recognizer (hi-IN,
/// prefer-offline) via the device bridge; this parser is deliberately
/// tolerant of how that recognizer writes Hinglish — "torch jalao",
/// "टॉर्च जलाओ" and "flashlight on karo" all land on the same intent.
library;

import 'vision_snapshot.dart';
enum OfflineIntent {
  torch,
  alarm,
  timer,
  openApp,
  call,
  reminder,
  battery,
  time,
  date,
  morningBrief,
  volume,
  brightness,
  openSettings,
  macroRun,
  macroList,
  memoryList,
  memoryForget,
  memorySave,
  handoffSend,
  handoffInbox,
  handoffRingGuide,
  handoffRingStop,
  vision,
  visionScreen,
  credentialFill,
  credentialList,
  help,
  unknown,
}

class OfflineCommand {
  final OfflineIntent intent;

  /// What the user actually said/typed.
  final String rawText;

  /// Lower-cased, Devanagari vocabulary folded to Roman where known.
  final String normalized;

  /// Existing ToolExecutor tool to run, when this intent maps to one.
  final String? toolName;
  final Map<String, dynamic> toolArgs;

  /// Parsed slots (hour/minute, app, contact, seconds, ...) for replies
  /// and tests.
  final Map<String, Object?> slots;

  /// Hinglish reply to use when a slot is missing or for direct answers.
  final String? spokenHint;

  const OfflineCommand({
    required this.intent,
    required this.rawText,
    required this.normalized,
    this.toolName,
    this.toolArgs = const {},
    this.slots = const {},
    this.spokenHint,
  });

  bool get isUnknown => intent == OfflineIntent.unknown;

  /// Calls must never happen silently offline: they route through the
  /// make_call tool, which is confirm-tier in ActionSafety.
  bool get needsConfirmation =>
      intent == OfflineIntent.call ||
      intent == OfflineIntent.memoryForget ||
      intent == OfflineIntent.credentialFill;
}

class OfflineHinglishParser {
  static const List<String> exampleCommands = [
    'Torch jalao',
    'Subah 7 baje ka alarm lagao',
    '5 minute ka timer lagao',
    'WhatsApp kholo',
    'Battery kitni hai?',
    'Time kya hua hai?',
    'Morning brief sunao',
    'Volume badhao',
    'Kal 10 baje yaad dilana meeting hai',
    'Rahul ko call karo',
    'Video mode',
    'Macro chalao video mode',
    'Mere macros batao',
    'Kya yaad hai tumhe?',
    'Yaad rakho mera office 10 baje khulta hai',
    'Bhool jao office wali baat',
    'PC par bhej do https://example.com',
    'PC se kya aaya hai?',
    'Phone bajao',
    'Screen par kya hai?',
    'Ye kya hai?',
  ];

  static const String helpText =
      'Offline mode me main ye kar sakti hoon: torch jalana ya band karna, '
      'alarm aur timer lagana, app kholna, battery aur time batana, '
      'volume aur brightness badalna, reminder lagana, morning brief '
      'sunana, aapke sikhaaye hue macros chalana (naam bolo, jaise "video mode"), '
      'yaadein batana ("kya yaad hai tumhe"), nayi baat yaad rakhna '
      '("yaad rakho ...") aur bhoolna ("bhool jao ...", confirm ke baad), '
      'PC par link/note bhejna ("PC par bhej do ...") aur PC se aaya '
      'hua padhna ("PC se kya aaya hai"), screen ka text padhna '
      '("screen par kya hai"), photo dekhne ke liye internet chahiye, '
      'aur call karna — call se pehle main hamesha confirm karungi. '
      'Example bolo: "torch jalao", "subah saat baje ka alarm lagao", '
      '"WhatsApp kholo", ya "battery kitni hai".';

  static const String fallbackText =
      'Sorry, ye offline mode me samajh nahi aaya. Main bina internet ke '
      'torch, alarm, timer, app kholna, battery, time, volume, reminder '
      'aur morning brief kar sakti hoon. Example: "torch jalao" ya '
      '"subah 7 baje ka alarm lagao". Baaki kaam ke liye internet on karke '
      'online mode me bolo.';

  static OfflineCommand parse(String input, {DateTime? now}) {
    final raw = input.trim();
    final normalized = normalize(raw);
    final tokens = normalized.isEmpty
        ? const <String>[]
        : normalized.split(' ').where((t) => t.isNotEmpty).toList();
    final text = tokens.join(' ');
    final at = now ?? DateTime.now();

    OfflineCommand make(
      OfflineIntent intent, {
      String? toolName,
      Map<String, dynamic> toolArgs = const {},
      Map<String, Object?> slots = const {},
      String? spokenHint,
    }) {
      return OfflineCommand(
        intent: intent,
        rawText: raw,
        normalized: text,
        toolName: toolName,
        toolArgs: toolArgs,
        slots: slots,
        spokenHint: spokenHint,
      );
    }

    if (tokens.isEmpty) {
      return make(OfflineIntent.unknown, spokenHint: fallbackText);
    }

    bool has(String word) => tokens.contains(word);
    bool hasAny(List<String> words) => words.any(tokens.contains);
    bool phrase(String p) => ' $text '.contains(' $p ');

    // Help first: "kya kya kar sakti ho" contains no other intent word,
    // but "madad karo torch jalane me" should still help, not act.
    if (hasAny(['madad', 'help']) ||
        phrase('kya kya kar sakti') ||
        phrase('kya kar sakti') ||
        phrase('commands batao') ||
        phrase('offline me kya')) {
      return make(OfflineIntent.help, spokenHint: helpText);
    }

    // Vision (Update 8): screen text works offline; camera photo
    // needs internet (one Gemini call), so explain instead of failing.
    final visionCommand = VisionCommandParser.parse(text);
    if (visionCommand != null) {
      if (visionCommand.needsCamera) {
        return make(
          OfflineIntent.vision,
          slots: {'visionMode': visionCommand.mode.name},
          spokenHint: VisionCommandParser.offlineExplain,
        );
      }
      return make(
        OfflineIntent.visionScreen,
        slots: {'query': visionCommand.query},
      );
    }

    // Macros (Update 4): exact trigger phrases are matched by the
    // controller before parsing; these generic forms land here.
    if (phrase('mere macros') ||
        phrase('macros batao') ||
        phrase('macro batao') ||
        phrase('macro list') ||
        phrase('skills batao') ||
        phrase('mere skills')) {
      return make(OfflineIntent.macroList);
    }
    if ((has('macro') || has('skill')) && hasAny(['chalao', 'chala', 'run'])) {
      final query = tokens
          .where(
            (t) => !{
              'macro',
              'skill',
              'chalao',
              'chala',
              'run',
              'karo',
              'kar',
              'do',
              'rose',
              'please',
            }.contains(t),
          )
          .join(' ')
          .trim();
      return make(
        OfflineIntent.macroRun,
        slots: {'macroQuery': query},
        spokenHint: query.isEmpty
            ? 'Kaunsa macro chalau? Example: "macro chalao video mode".'
            : null,
      );
    }

    // Phone ↔ PC handoff (Update 7). Payload comes from the raw text
    // so links survive normalization.
    if (phrase('pc se kya aaya') ||
        phrase('pc se kya aya') ||
        phrase('computer se kya aaya') ||
        phrase('pc wala inbox') ||
        phrase('pc inbox')) {
      return make(OfflineIntent.handoffInbox);
    }
    if (phrase('bajna band') ||
        phrase('ring band') ||
        phrase('bajana band') ||
        phrase('phone band karo bajna')) {
      return make(OfflineIntent.handoffRingStop);
    }
    if (phrase('phone bajao') ||
        phrase('phone bajana') ||
        phrase('find my phone') ||
        phrase('phone dhundho')) {
      return make(
        OfflineIntent.handoffRingGuide,
        spokenHint:
            'Phone bajana PC se hota hai: PC browser me handoff page '
            'kholo aur "Phone bajao" dabao, ya script se ring chalao. '
            'Pehle Rose me Phone ↔ PC handoff ON rakho. Baj raha ho to '
            'bolo "bajna band karo".',
      );
    }
    if ((has('pc') || has('computer') || has('laptop')) &&
        hasAny(['bhej', 'bhejo', 'bhejna', 'send'])) {
      var payload = raw
          .replaceFirst(
            RegExp(
              r'^(rose[, ]*)?(yeh|ye|is|isko)?\s*'
              r'(pc|computer|laptop)\s+(par|pe|ko|me|mein)\s+'
              r'(bhej\s*do|bhejo|bhej|send\s*karo|send)[, :]*',
              caseSensitive: false,
            ),
            '',
          )
          .replaceFirst(
            RegExp(
              r'\s*(pc|computer|laptop)\s+(par|pe|ko|me|mein)\s+'
              r'(bhej\s*do|bhejo|bhej|send\s*karo|send)\s*$',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
      if (payload.toLowerCase() == text) payload = '';
      return make(
        OfflineIntent.handoffSend,
        slots: {'payload': payload},
        spokenHint: payload.isEmpty
            ? 'Kya bhejun PC par? Example: "PC par bhej do '
                  'https://example.com" ya koi note bolo.'
            : null,
      );
    }

    // Credential Locker (Update 9): fill saved login natively.
    // The secret never enters this parser or the agent context.
    if (phrase('mere passwords') ||
        phrase('saved login batao') ||
        phrase('locker me kya hai') ||
        phrase('credentials batao')) {
      return make(OfflineIntent.credentialList, toolName: 'list_credentials');
    }
    if ((has('password') || has('login') || has('username') ||
            phrase('authenticator code') || phrase('totp code')) &&
        hasAny(['bhar', 'bharo', 'daal', 'daalo', 'lagao', 'karo', 'kar'])) {
      final field = phrase('authenticator code') || phrase('totp code')
          ? 'totp'
          : has('username')
          ? 'username'
          : 'password';
      return make(
        OfflineIntent.credentialFill,
        toolName: 'use_credential',
        toolArgs: {'field': field},
        slots: {'field': field},
      );
    }

    if (phrase('morning brief') ||
        phrase('brief sunao') ||
        phrase('aaj ka brief') ||
        phrase('notifications sunao')) {
      return make(
        OfflineIntent.morningBrief,
        toolName: 'get_morning_brief',
        toolArgs: {'demo': false, 'includePromo': false},
      );
    }

    if (has('battery')) {
      return make(OfflineIntent.battery, toolName: 'get_device_status');
    }

    if (phrase('kitne baje') ||
        phrase('time kya') ||
        phrase('samay kya') ||
        phrase('time batao') ||
        phrase('samay batao')) {
      return make(OfflineIntent.time, spokenHint: timeText(at));
    }

    if (hasAny(['taarikh', 'tareekh', 'date']) ||
        phrase('kaun sa din') ||
        phrase('konsa din') ||
        phrase('aaj kya din')) {
      return make(OfflineIntent.date, spokenHint: dateText(at));
    }

    // Memories (Update 6): list / forget / save, before reminder so
    // "yaad rakho" is not mistaken for "yaad dilana".
    if (phrase('kya yaad hai') ||
        phrase('tumhe kya yaad') ||
        phrase('meri yaadein') ||
        phrase('yaadein batao') ||
        phrase('memories batao') ||
        phrase('kya kya yaad')) {
      return make(
        OfflineIntent.memoryList,
        toolName: 'list_memories',
        toolArgs: {'limit': 10},
      );
    }
    if (phrase('bhool jao') || phrase('bhool ja') || has('forget')) {
      final query = tokens
          .where(
            (t) => !{
              'bhool',
              'jao',
              'ja',
              'forget',
              'ye',
              'yeh',
              'woh',
              'wo',
              'baat',
              'memory',
              'yaad',
              'rose',
              'please',
              'karo',
              'kar',
              'do',
              'delete',
            }.contains(t),
          )
          .join(' ')
          .trim();
      return make(
        OfflineIntent.memoryForget,
        toolName: query.isEmpty ? null : 'forget_memory',
        toolArgs: {'query': query},
        slots: {'query': query},
        spokenHint: query.isEmpty
            ? 'Kya bhool jaun? Example: "bhool jao office wali baat".'
            : null,
      );
    }
    if (phrase('yaad rakho') ||
        phrase('yaad rakhna') ||
        phrase('yaad kar lo')) {
      final idx = text.indexOf('yaad');
      var content = idx >= 0 ? raw.substring(0) : raw;
      // Strip the command prefix from the raw text, keep the fact itself.
      content = content
          .replaceFirst(
            RegExp(
              r'^(rose[, ]*)?(yaad\s+(rakho|rakhna|kar\s+lo))[, :]*',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
      if (content.isEmpty || content.toLowerCase() == text) {
        content = tokens
            .where(
              (t) =>
                  !{'yaad', 'rakho', 'rakhna', 'kar', 'lo', 'rose'}.contains(t),
            )
            .join(' ')
            .trim();
      }
      return make(
        OfflineIntent.memorySave,
        toolName: content.isEmpty ? null : 'save_memory',
        toolArgs: {'content': content, 'category': 'note', 'importance': 4},
        slots: {'content': content},
        spokenHint: content.isEmpty
            ? 'Kya yaad rakhun? Example: "yaad rakho mera office 10 baje khulta hai".'
            : null,
      );
    }

    // Reminder before alarm: "kal 10 baje yaad dilana" has a time but is
    // not an alarm.
    if (phrase('yaad dila') ||
        phrase('yaad dilana') ||
        phrase('yaad dilao') ||
        has('reminder')) {
      return _parseReminder(make, tokens, text, at);
    }

    if (has('alarm')) {
      final time = _extractTime(tokens);
      if (time == null) {
        return make(
          OfflineIntent.alarm,
          spokenHint: 'Alarm kitne baje ka lagau? Example: "subah 7 baje ka alarm lagao".',
        );
      }
      return make(
        OfflineIntent.alarm,
        toolName: 'set_alarm',
        toolArgs: {'hour': time.$1, 'minute': time.$2, 'label': 'Rose alarm'},
        slots: {'hour': time.$1, 'minute': time.$2},
      );
    }

    if (has('timer')) {
      final seconds = _extractDurationSeconds(tokens);
      if (seconds == null) {
        return make(
          OfflineIntent.timer,
          spokenHint:
              'Timer kitni der ka lagau? Example: "5 minute ka timer lagao".',
        );
      }
      return make(
        OfflineIntent.timer,
        toolName: 'set_timer',
        toolArgs: {'seconds': seconds, 'label': 'Rose timer'},
        slots: {'seconds': seconds},
      );
    }

    if (has('call') || phrase('phone karo') || phrase('phone lagao')) {
      final contact = _extractContact(tokens);
      if (contact == null || contact.isEmpty) {
        return make(
          OfflineIntent.call,
          spokenHint: 'Kisko call karun? Example: "Rahul ko call karo".',
        );
      }
      return make(
        OfflineIntent.call,
        toolName: 'make_call',
        toolArgs: {'target': contact, 'directCall': true},
        slots: {'contact': contact},
      );
    }

    // Wi-Fi / Bluetooth: Android does not let apps toggle these silently
    // on modern versions, so open the right settings page instead.
    if (hasAny(['wifi', 'wi-fi', 'bluetooth'])) {
      final section = has('bluetooth') ? 'bluetooth' : 'wifi';
      return make(
        OfflineIntent.openSettings,
        toolName: 'open_system_settings',
        toolArgs: {'section': section},
        slots: {'section': section},
        spokenHint: section == 'wifi'
            ? 'Wi-Fi settings khol rahi hoon — Android apps ko chupke se '
                  'Wi-Fi on/off nahi karne deta.'
            : 'Bluetooth settings khol rahi hoon — Android apps ko chupke '
                  'se Bluetooth on/off nahi karne deta.',
      );
    }

    if (hasAny(['torch', 'flashlight', 'flash'])) {
      final off = hasAny(['band', 'off', 'bujhao', 'bujhado', 'bujha']);
      return make(
        OfflineIntent.torch,
        toolName: 'set_flashlight',
        toolArgs: {'enabled': !off},
        slots: {'enabled': !off},
      );
    }

    if (hasAny(['volume', 'awaaz', 'awaz', 'sound'])) {
      return _parseVolume(make, tokens);
    }

    if (has('brightness')) {
      final percent =
          _extractPercent(tokens) ??
          (hasAny(['kam', 'dheere', 'down', 'ghatao']) ? 25 : 80);
      return make(
        OfflineIntent.brightness,
        toolName: 'set_brightness',
        toolArgs: {'percent': percent},
        slots: {'percent': percent},
      );
    }

    if (has('settings') && hasAny(['kholo', 'khol', 'open'])) {
      return make(
        OfflineIntent.openSettings,
        toolName: 'open_system_settings',
        toolArgs: {'section': 'general'},
        slots: {'section': 'general'},
      );
    }

    final app = _extractApp(tokens);
    if (app != null) {
      return make(
        OfflineIntent.openApp,
        toolName: 'open_app',
        toolArgs: {'app': app},
        slots: {'app': app},
      );
    }

    return make(OfflineIntent.unknown, spokenHint: fallbackText);
  }

  static OfflineCommand _parseVolume(
    OfflineCommand Function(
      OfflineIntent, {
      String? toolName,
      Map<String, dynamic> toolArgs,
      Map<String, Object?> slots,
      String? spokenHint,
    })
    make,
    List<String> tokens,
  ) {
    bool hasAny(List<String> w) => w.any(tokens.contains);
    final percent = _extractPercent(tokens);
    if (percent != null) {
      return make(
        OfflineIntent.volume,
        toolName: 'control_volume',
        toolArgs: {'stream': 'media', 'percent': percent},
        slots: {'percent': percent},
      );
    }
    final direction = hasAny(['mute', 'chup', 'band'])
        ? 'mute'
        : hasAny(['unmute'])
        ? 'unmute'
        : hasAny(['kam', 'dheere', 'down', 'ghatao', 'slow'])
        ? 'down'
        : 'up';
    return make(
      OfflineIntent.volume,
      toolName: 'control_volume',
      toolArgs: {'stream': 'media', 'direction': direction},
      slots: {'direction': direction},
    );
  }

  static OfflineCommand _parseReminder(
    OfflineCommand Function(
      OfflineIntent, {
      String? toolName,
      Map<String, dynamic> toolArgs,
      Map<String, Object?> slots,
      String? spokenHint,
    })
    make,
    List<String> tokens,
    String text,
    DateTime now,
  ) {
    // Relative: "10 minute baad yaad dilana paani peena hai"
    final relativeSeconds = _extractDurationSeconds(tokens);
    final time = _extractTime(tokens);
    String? scheduleValue;
    String whenLabel = '';
    if (relativeSeconds != null &&
        !tokens.contains('baje') &&
        !tokens.any((t) => RegExp(r'^\d{1,2}:\d{2}$').hasMatch(t))) {
      final minutes = (relativeSeconds / 60).ceil().clamp(1, 60 * 24 * 30);
      scheduleValue = '${minutes}m';
      whenLabel = '$minutes minute baad';
    } else if (time != null) {
      var day = DateTime(now.year, now.month, now.day, time.$1, time.$2);
      if (tokens.contains('parso')) {
        day = day.add(const Duration(days: 2));
        whenLabel = 'parso';
      } else if (tokens.contains('kal') || !day.isAfter(now)) {
        day = day.add(const Duration(days: 1));
        whenLabel = 'kal';
      } else {
        whenLabel = 'aaj';
      }
      scheduleValue =
          '${day.year}-${_two(day.month)}-${_two(day.day)} '
          '${_two(day.hour)}:${_two(day.minute)}';
      whenLabel = '$whenLabel ${_clockLabel(day.hour, day.minute)} baje';
    }
    if (scheduleValue == null) {
      return make(
        OfflineIntent.reminder,
        spokenHint:
            'Reminder kab ka lagau? Example: "kal 10 baje yaad dilana '
            'meeting hai" ya "10 minute baad yaad dilana".',
      );
    }
    final title = _reminderTitle(tokens);
    return make(
      OfflineIntent.reminder,
      toolName: 'create_reminder_or_cron',
      toolArgs: {
        'title': title,
        'instruction': 'Reminder: $title',
        'scheduleType': 'once',
        'scheduleValue': scheduleValue,
        'autoExecute': false,
        'actionType': 'agent',
        'actionTarget': '',
      },
      slots: {'title': title, 'whenLabel': whenLabel},
    );
  }

  static String _reminderTitle(List<String> tokens) {
    const drop = {
      'yaad',
      'dila',
      'dilana',
      'dilao',
      'reminder',
      'lagao',
      'laga',
      'do',
      'karo',
      'kal',
      'aaj',
      'parso',
      'subah',
      'dopahar',
      'shaam',
      'raat',
      'baje',
      'baad',
      'minute',
      'minutes',
      'ghanta',
      'ghante',
      'second',
      'seconds',
      'hai',
      'mujhe',
      'rose',
      'please',
      'kripya',
      'am',
      'pm',
    };
    final kept = tokens
        .where(
          (t) =>
              !drop.contains(t) &&
              _numberValue(t) == null &&
              !RegExp(r'^\d{1,2}:\d{2}$').hasMatch(t),
        )
        .toList();
    if (kept.isEmpty) return 'Reminder';
    final title = kept.join(' ');
    return title[0].toUpperCase() + title.substring(1);
  }

  static String? _extractContact(List<String> tokens) {
    // "<name> ko call karo" / "<name> ko phone karo"
    final ko = tokens.indexOf('ko');
    if (ko > 0) {
      final name = tokens
          .sublist(0, ko)
          .where((t) => !{'rose', 'please', 'kripya'}.contains(t))
          .join(' ')
          .trim();
      if (name.isNotEmpty) return _titleCase(name);
    }
    // "call <name>" / "call karo <name> ko"
    final callIdx = tokens.indexOf('call');
    if (callIdx >= 0 && callIdx + 1 < tokens.length) {
      final rest = tokens
          .sublist(callIdx + 1)
          .where(
            (t) => !{'karo', 'kardo', 'lagao', 'milao', 'ko', 'do'}.contains(t),
          )
          .join(' ')
          .trim();
      if (rest.isNotEmpty) return _titleCase(rest);
    }
    // A bare phone number anywhere in the command.
    for (final t in tokens) {
      if (RegExp(r'^\+?\d{10,13}$').hasMatch(t)) return t;
    }
    return null;
  }

  static const Map<String, String> _appAliases = {
    'whatsapp': 'WhatsApp',
    'youtube': 'YouTube',
    'instagram': 'Instagram',
    'gmail': 'Gmail',
    'chrome': 'Chrome',
    'camera': 'Camera',
    'gallery': 'Gallery',
    'photos': 'Photos',
    'maps': 'Maps',
    'calculator': 'Calculator',
    'calendar': 'Calendar',
    'clock': 'Clock',
    'ghadi': 'Clock',
    'telegram': 'Telegram',
    'spotify': 'Spotify',
    'netflix': 'Netflix',
    'amazon': 'Amazon',
    'flipkart': 'Flipkart',
    'facebook': 'Facebook',
    'twitter': 'Twitter',
    'phone': 'Phone',
    'dialer': 'Phone',
    'messages': 'Messages',
    'sms': 'Messages',
    'contacts': 'Contacts',
    'files': 'Files',
    'fiverr': 'Fiverr',
    'paytm': 'Paytm',
    'phonepe': 'PhonePe',
    'gpay': 'Google Pay',
  };

  static String? _extractApp(List<String> tokens) {
    final openIdx = tokens.indexWhere(
      (t) => {'kholo', 'khol', 'open', 'launch', 'chalao'}.contains(t),
    );
    if (openIdx < 0) return null;
    // "play store kholo" / "google pay kholo" style two-word apps.
    final joined = tokens.join(' ');
    if (joined.contains('play store')) return 'Play Store';
    if (joined.contains('google pay')) return 'Google Pay';
    for (final t in tokens) {
      final alias = _appAliases[t];
      if (alias != null) return alias;
    }
    // "<app> kholo" with an unknown app name: pass it through.
    if (openIdx > 0) {
      final name = tokens
          .sublist(0, openIdx)
          .where((t) => !{'rose', 'please', 'kripya', 'app'}.contains(t))
          .join(' ')
          .trim();
      if (name.isNotEmpty) return _titleCase(name);
    }
    if (openIdx + 1 < tokens.length) {
      final name = tokens
          .sublist(openIdx + 1)
          .where((t) => !{'do', 'karo', 'app'}.contains(t))
          .join(' ')
          .trim();
      if (name.isNotEmpty) return _titleCase(name);
    }
    return null;
  }

  /// Extract (hour24, minute) from digits ("7:30", "7 baje"), Hindi number
  /// words ("saat baje", "saadhe saat") and period words
  /// (subah/dopahar/shaam/raat, am/pm).
  static (int, int)? _extractTime(List<String> tokens) {
    int? hour;
    var minute = 0;
    var halfPast = false;

    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      final hm = RegExp(r'^(\d{1,2})[:.](\d{2})$').firstMatch(t);
      if (hm != null) {
        hour = int.parse(hm.group(1)!);
        minute = int.parse(hm.group(2)!);
        break;
      }
      if (t == 'saadhe' || t == 'sadhe') halfPast = true;
      final value = _numberAt(tokens, i);
      if (value != null) {
        final next = i + value.$2 < tokens.length ? tokens[i + value.$2] : null;
        // A number only counts as an hour when followed by baje/bajkar,
        // preceded by saadhe, or when it is the only number present
        // ("alarm 7", "alarm saat").
        if (next == 'baje' || next == 'bajkar' || halfPast) {
          hour = value.$1;
          if (next == 'bajkar') {
            final m = _numberAt(tokens, i + value.$2 + 1);
            if (m != null) minute = m.$1;
          }
          break;
        }
        hour ??= value.$1;
      }
    }
    if (hour == null || hour > 23) return null;
    if (halfPast) minute = 30;
    if (minute > 59) minute = 0;

    final period = tokens.firstWhere(
      (t) => {'subah', 'dopahar', 'shaam', 'raat', 'am', 'pm'}.contains(t),
      orElse: () => '',
    );
    switch (period) {
      case 'pm':
      case 'shaam':
      case 'dopahar':
        if (hour < 12) hour += 12;
      case 'raat':
        if (hour == 12) {
          hour = 0;
        } else if (hour < 12 && hour >= 7) {
          hour += 12;
        }
      case 'am':
      case 'subah':
        if (hour == 12) hour = 0;
    }
    return (hour, minute);
  }

  static int? _extractDurationSeconds(List<String> tokens) {
    for (var i = 0; i < tokens.length; i++) {
      final t = tokens[i];
      if ((t == 'aadha' || t == 'aadhe') &&
          i + 1 < tokens.length &&
          tokens[i + 1].startsWith('ghant')) {
        return 30 * 60;
      }
      if (t == 'dedh' &&
          i + 1 < tokens.length &&
          tokens[i + 1].startsWith('ghant')) {
        return 90 * 60;
      }
      final value = _numberAt(tokens, i);
      if (value == null) continue;
      final unitIdx = i + value.$2;
      if (unitIdx >= tokens.length) continue;
      final unit = tokens[unitIdx];
      if (unit.startsWith('second') || unit == 'sec') return value.$1;
      if (unit.startsWith('minute') || unit == 'min') return value.$1 * 60;
      if (unit.startsWith('ghant') || unit.startsWith('hour')) {
        return value.$1 * 3600;
      }
    }
    return null;
  }

  static int? _extractPercent(List<String> tokens) {
    for (var i = 0; i < tokens.length; i++) {
      final value = _numberAt(tokens, i);
      if (value == null) continue;
      final next = i + value.$2 < tokens.length ? tokens[i + value.$2] : null;
      if (next == 'percent' || next == '%') {
        return value.$1.clamp(0, 100);
      }
      // Bare number with volume/brightness ("volume 50") counts too, but
      // only when it is not a clock hour ("7 baje" handled elsewhere).
      if (next != 'baje' && value.$1 <= 100) return value.$1;
    }
    return null;
  }

  /// Number at [i] as (value, tokensConsumed); handles Hindi/English
  /// number words and tens+unit compounds ("bees paanch" = 25).
  static (int, int)? _numberAt(List<String> tokens, int i) {
    if (i >= tokens.length) return null;
    final first = _numberValue(tokens[i]);
    if (first == null) return null;
    if (first >= 20 && first % 10 == 0 && i + 1 < tokens.length) {
      final second = _numberValue(tokens[i + 1]);
      if (second != null && second < 10) return (first + second, 2);
    }
    return (first, 1);
  }

  static int? _numberValue(String token) {
    final digits = int.tryParse(token);
    if (digits != null) return digits;
    return _numberWords[token];
  }

  static const Map<String, int> _numberWords = {
    // Hindi / Hinglish
    'ek': 1, 'do': 2, 'teen': 3, 'char': 4, 'chaar': 4, 'paanch': 5,
    'panch': 5, 'chhah': 6, 'chhe': 6, 'saat': 7, 'aath': 8, 'nau': 9,
    'dus': 10, 'das': 10, 'gyarah': 11, 'barah': 12, 'terah': 13,
    'chaudah': 14, 'pandrah': 15, 'solah': 16, 'satrah': 17,
    'atharah': 18, 'unnees': 19, 'bees': 20, 'tees': 30, 'chalis': 40,
    'pachaas': 50, 'saath': 60, 'sattar': 70, 'assi': 80, 'nabbe': 90,
    'sau': 100,
    // English (recognizer often mixes these in)
    'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6,
    'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10, 'eleven': 11,
    'twelve': 12, 'fifteen': 15, 'twenty': 20, 'thirty': 30,
    'forty': 40, 'fifty': 50, 'sixty': 60, 'hundred': 100,
  };

  /// Devanagari vocabulary the hi-IN recognizer commonly emits, folded to
  /// the Roman forms the parser matches on. Unknown Devanagari words
  /// (contact/app names) pass through unchanged.
  static const Map<String, String> _devanagariWords = {
    'टॉर्च': 'torch',
    'ये': 'ye',
    'यह': 'ye',
    'फोटो': 'photo',
    'पढ़ो': 'padho',
    'पढ़कर': 'padh',
    'स्क्रीन': 'screen',
    'कहाँ': 'kahan',
    'सामने': 'saamne',
    'देखो': 'dekho',
    'दस्तावेज़': 'document',
    'समझाओ': 'samjhao',
    'लिखा': 'likha',
    'फ्लैशलाइट': 'flashlight',
    'चालू': 'chalu',
    'बंद': 'band',
    'करो': 'karo',
    'कर': 'kar',
    'दो': 'do',
    'खोलो': 'kholo',
    'खोल': 'khol',
    'अलार्म': 'alarm',
    'लगाओ': 'lagao',
    'लगाना': 'lagana',
    'सुबह': 'subah',
    'शाम': 'shaam',
    'रात': 'raat',
    'दोपहर': 'dopahar',
    'बजे': 'baje',
    'बजकर': 'bajkar',
    'टाइमर': 'timer',
    'मिनट': 'minute',
    'सेकंड': 'second',
    'घंटा': 'ghanta',
    'घंटे': 'ghante',
    'कॉल': 'call',
    'फोन': 'phone',
    'पीसी': 'pc',
    'कंप्यूटर': 'computer',
    'भेजो': 'bhejo',
    'भेज': 'bhej',
    'बजाओ': 'bajao',
    'आया': 'aaya',
    'से': 'se',
    'पर': 'par',
    'बैटरी': 'battery',
    'कितनी': 'kitni',
    'कितने': 'kitne',
    'है': 'hai',
    'हैं': 'hain',
    'समय': 'samay',
    'क्या': 'kya',
    'हुआ': 'hua',
    'आज': 'aaj',
    'कल': 'kal',
    'परसों': 'parso',
    'कौन': 'kaun',
    'रखो': 'rakho',
    'भूल': 'bhool',
    'जाओ': 'jao',
    'तुम्हें': 'tumhe',
    'मेरी': 'meri',
    'सा': 'sa',
    'दिन': 'din',
    'तारीख': 'taarikh',
    'याद': 'yaad',
    'दिलाना': 'dilana',
    'दिलाओ': 'dilao',
    'आवाज़': 'awaaz',
    'आवाज': 'awaaz',
    'तेज़': 'tez',
    'तेज': 'tez',
    'धीरे': 'dheere',
    'कम': 'kam',
    'ज़्यादा': 'zyada',
    'ज्यादा': 'zyada',
    'ब्राइटनेस': 'brightness',
    'वाईफाई': 'wifi',
    'ब्लूटूथ': 'bluetooth',
    'सेटिंग': 'settings',
    'सेटिंग्स': 'settings',
    'मदद': 'madad',
    'जलाओ': 'jalao',
    'बुझाओ': 'bujhao',
    'बढ़ाओ': 'badhao',
    'घटाओ': 'ghatao',
    'सुनाओ': 'sunao',
    'बताओ': 'batao',
    'साढ़े': 'saadhe',
    'आधा': 'aadha',
    'डेढ़': 'dedh',
    'बाद': 'baad',
    'को': 'ko',
    'का': 'ka',
    'की': 'ki',
    'मुझे': 'mujhe',
    'व्हाट्सएप': 'whatsapp',
    'यूट्यूब': 'youtube',
    'इंस्टाग्राम': 'instagram',
    'जीमेल': 'gmail',
    'कैमरा': 'camera',
    'गैलरी': 'gallery',
    'क्रोम': 'chrome',
    'मैप्स': 'maps',
    'एक': 'ek',
    'तीन': 'teen',
    'चार': 'char',
    'पांच': 'paanch',
    'पाँच': 'paanch',
    'छह': 'chhah',
    'सात': 'saat',
    'आठ': 'aath',
    'नौ': 'nau',
    'दस': 'dus',
    'ग्यारह': 'gyarah',
    'बारह': 'barah',
    'तेरह': 'terah',
    'चौदह': 'chaudah',
    'पंद्रह': 'pandrah',
    'सोलह': 'solah',
    'सत्रह': 'satrah',
    'अठारह': 'atharah',
    'उन्नीस': 'unnees',
    'बीस': 'bees',
    'तीस': 'tees',
    'चालीस': 'chalis',
    'पचास': 'pachaas',
    'साठ': 'saath',
    'सौ': 'sau',
    'रोज़': 'roz',
  };

  static String normalize(String input) {
    var s = input.toLowerCase().trim();
    // Devanagari digits -> ASCII.
    const devDigits = '०१२३४५६७८९';
    for (var i = 0; i < devDigits.length; i++) {
      s = s.replaceAll(devDigits[i], '$i');
    }
    // Keep digit:digit intact, drop other punctuation.
    s = s.replaceAllMapped(
      RegExp(r'(\d)[:.](\d{2})\b'),
      (m) => '${m.group(1)}:${m.group(2)}',
    );
    s = s.replaceAll(
      RegExp(
        r'[?!.,;।|/\\()\[\]{}"'
        "'"
        r']',
      ),
      ' ',
    );
    final words = s
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .map((w) => _devanagariWords[w] ?? w)
        .toList();
    return words.join(' ');
  }

  static String timeText(DateTime now) {
    final period = now.hour < 5
        ? 'raat'
        : now.hour < 12
        ? 'subah'
        : now.hour < 16
        ? 'dopahar'
        : now.hour < 20
        ? 'shaam'
        : 'raat';
    return 'Abhi $period ke ${_clockLabel(now.hour, now.minute)} baje hain.';
  }

  static String dateText(DateTime now) {
    const days = [
      'Somvaar',
      'Mangalvaar',
      'Budhvaar',
      'Guruvaar',
      'Shukravaar',
      'Shanivaar',
      'Ravivaar',
    ];
    const months = [
      'January',
      'February',
      'March',
      'April',
      'May',
      'June',
      'July',
      'August',
      'September',
      'October',
      'November',
      'December',
    ];
    return 'Aaj ${days[now.weekday - 1]} hai, ${now.day} '
        '${months[now.month - 1]} ${now.year}.';
  }

  static String clockLabel(int hour24, int minute) =>
      _clockLabel(hour24, minute);

  static String _clockLabel(int hour24, int minute) {
    final h12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
    if (minute == 0) return '$h12';
    return '$h12:${_two(minute)}';
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  static String _titleCase(String s) => s
      .split(' ')
      .map((w) => w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}')
      .join(' ');
}
