/// Action safety tiers for Rose.
///
/// Every tool call the model makes is classified before it runs:
///
/// - [ActionTier.safe] runs immediately (reads and easily reversible
///   actions like torch, volume, scrolling).
/// - [ActionTier.confirm] needs the user to tap Allow on a confirm card
///   that shows exactly what Rose is about to do (sending a message,
///   calling, deleting, changing connectivity settings, ADB shell, ...).
/// - [ActionTier.blocked] never runs (completing a payment, typing an
///   OTP/UPI PIN, destructive shell commands, unknown tools).
///
/// This file is pure Dart with no Flutter imports so the classifier can be
/// unit tested on its own. The biometric UPI gate in ToolExecutor still
/// applies on top of these tiers and is not weakened by them.
library;

enum ActionTier { safe, confirm, blocked }

/// How much Rose asks before acting. Chosen by the user in Settings.
///
/// - [safe] (default): every confirm-tier action shows a confirm card.
/// - [balanced]: confirm cards follow the per-category toggles in
///   [SafetyPreferences]; high-risk actions (ADB/PC shell, camera,
///   banking-app taps) always ask.
/// - [fullAccess]: no confirm cards at all. The blocked tier (payments,
///   OTP/PIN typing, destructive commands), the biometric UPI gate, the
///   prompt-injection guard and the action log stay on in every mode.
enum SafetyMode {
  safe,
  balanced,
  fullAccess;

  String get label => switch (this) {
    SafetyMode.safe => 'Safe',
    SafetyMode.balanced => 'Balanced',
    SafetyMode.fullAccess => 'Full Access',
  };

  String get description => switch (this) {
    SafetyMode.safe =>
      'Har sensitive action se pehle confirm card. Sabse safe.',
    SafetyMode.balanced =>
      'Neeche wale toggles ke hisaab se confirm card. ADB/PC, camera '
          'aur banking app hamesha poochte hain.',
    SafetyMode.fullAccess =>
      'Koi confirm card nahi, Rose seedha kaam karegi. Payment/OTP '
          'block, biometric gate aur injection guard phir bhi ON rahenge.',
  };

  static SafetyMode fromName(String? name) => SafetyMode.values.firstWhere(
    (mode) => mode.name == name,
    orElse: () => SafetyMode.safe,
  );
}

/// Which family a confirm-tier action belongs to, for the per-category
/// toggles that apply in [SafetyMode.balanced].
enum SafetyCategory { send, delete, settings, system }

/// The user's safety configuration: mode plus per-category toggles.
class SafetyPreferences {
  final SafetyMode mode;
  final bool confirmSendMessages;
  final bool confirmDelete;
  final bool confirmSettingsChanges;

  const SafetyPreferences({
    this.mode = SafetyMode.safe,
    this.confirmSendMessages = true,
    this.confirmDelete = true,
    this.confirmSettingsChanges = true,
  });

  bool categoryEnabled(SafetyCategory category) => switch (category) {
    SafetyCategory.send => confirmSendMessages,
    SafetyCategory.delete => confirmDelete,
    SafetyCategory.settings => confirmSettingsChanges,
    SafetyCategory.system => true,
  };
}

class SafetyDecision {
  final String toolName;
  final ActionTier tier;

  /// Why the action landed in this tier, in plain language.
  final String reason;

  /// Exactly what Rose is about to do, shown on the confirm card.
  final String summary;

  /// High-risk confirm actions (shell/PC commands, camera, banking-app
  /// taps) that ask in Balanced mode even when their category toggle is
  /// off. In Safe mode everything asks; in Full Access nothing asks.
  final bool alwaysConfirm;

  final SafetyCategory category;

  const SafetyDecision({
    required this.toolName,
    required this.tier,
    required this.reason,
    required this.summary,
    this.alwaysConfirm = false,
    this.category = SafetyCategory.system,
  });

  bool get isBlocked => tier == ActionTier.blocked;

  /// Whether a confirm card must be shown under [prefs]. The blocked tier
  /// is unaffected by mode: it never runs, Full Access included.
  bool needsConfirmation(SafetyPreferences prefs) {
    if (tier != ActionTier.confirm) return false;
    return switch (prefs.mode) {
      SafetyMode.safe => true,
      SafetyMode.fullAccess => false,
      SafetyMode.balanced => alwaysConfirm || prefs.categoryEnabled(category),
    };
  }
}

/// Parse a spoken yes/no answer to a confirm card (English + Hinglish).
/// Returns true for yes, false for no, null when the utterance is not a
/// clear answer. Only short answers count, so a normal command that
/// happens to contain "haan" mid-sentence does not approve an action.
bool? parseSpokenConfirmation(String text) {
  final normalized = text
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z\u0900-\u097F\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (normalized.isEmpty || normalized.split(' ').length > 4) return null;
  const yes = {
    'yes',
    'yeah',
    'yep',
    'allow',
    'ok',
    'okay',
    'sure',
    'confirm',
    'haan',
    'ha',
    'han',
    'kar do',
    'kardo',
    'bhej do',
    'bhejdo',
    'theek hai',
    'thik hai',
    'हाँ',
    'हां',
    'कर दो',
    'भेज दो',
  };
  const no = {
    'no',
    'nope',
    'deny',
    'cancel',
    'stop',
    'nahi',
    'nahin',
    'na',
    'mat karo',
    'mat bhejo',
    'ruk jao',
    'नहीं',
    'ना',
    'मत करो',
    'रुक जाओ',
  };
  if (yes.contains(normalized)) return true;
  if (no.contains(normalized)) return false;
  return null;
}

class ActionSafety {
  static final RegExp _financialPattern = RegExp(
    r'(gpay|google\s*pay|phonepe|paytm|bhim|upi|bank|hdfc|icici|axis|kotak|sbi|cred|amazon\s*pay|mobikwik|freecharge|paisa)',
    caseSensitive: false,
  );

  /// Taps that complete a payment or destroy the device/account.
  static final RegExp _blockedTapPattern = RegExp(
    r'\b(pay\s*now|send\s*money|confirm\s*payment|complete\s*payment|transfer\s*now|enter\s*(upi\s*)?pin|delete\s*account|factory\s*reset|erase\s*all|format\s*(phone|device)|disable\s*play\s*protect|turn\s*off\s*security)\b',
    caseSensitive: false,
  );

  /// Taps with a side effect the user should approve first.
  static final RegExp _confirmTapPattern = RegExp(
    r'\b(send|delete|remove|uninstall|allow|grant|confirm|subscribe|buy|checkout|place\s*order|install|enable\s*accessibility|device\s*admin)\b',
    caseSensitive: false,
  );

  static final RegExp _destructiveShellPattern = RegExp(
    r'(rm\s+-rf\s+/(\s|$)|mkfs|dd\s+if=|reboot\s+(bootloader|recovery)|pm\s+grant|settings\s+put\s+secure|appops\s+set|setenforce\s+0|\bsu\b|wipe|format\s+[a-z]:|del\s+/[sq]|shutdown|pm\s+disable.*(security|protect))',
    caseSensitive: false,
  );

  static final RegExp _otpInTextPattern = RegExp(
    r'\b(otp|one[- ]time|verification\s*code|upi\s*pin)\b\D{0,24}\d{4,8}',
    caseSensitive: false,
  );

  static final RegExp _bareCodePattern = RegExp(r'^\d{4,8}$');

  static const Set<String> _safeTools = {
    'get_screen_state',
    'scroll_screen',
    'swipe_coordinates',
    'list_installed_apps',
    'set_flashlight',
    'control_volume',
    'set_ringer_mode',
    'media_control',
    'set_brightness',
    'get_clipboard',
    'set_clipboard',
    'search_contacts',
    'set_alarm',
    'set_timer',
    'get_notifications',
    'get_morning_brief',
    'triage_notifications',
    'get_device_status',
    'wake_screen',
    'wait_seconds',
    'save_memory',
    'search_memory',
    'set_user_profile',
    'list_reminders',
    'toggle_reminder',
    'toggle_dark_mode',
    'set_screen_timeout',
    'control_statusbar',
    'delegate_background_task',
    'recover_screen_popup',
    'analyze_screen_with_vision',
    'list_smart_routines',
    'get_app_usage_stats',
    'run_daily_digest',
    'web_search',
    'fetch_webpage',
    'stop_voice_session',
    'xyz_job_status',
    'manage_skills',
  };

  /// Rose never pushes code herself, in any mode.
  static final RegExp _gitPushPattern = RegExp(
    r'\bgit\b[^|;&\n]*\bpush\b',
    caseSensitive: false,
  );

  static final RegExp _xyzDestructivePattern = RegExp(
    r'(rm\s+-rf\s+/(\s|$|\*)|mkfs|dd\s+if=|shutdown|reboot|'
    r'git\s+reset\s+--hard|git\s+clean\s+-[a-z]*f)',
    caseSensitive: false,
  );

  /// Connectivity / location changes: reversible, but they change device
  /// state in ways the user notices, so they ask first when the confirm
  /// setting is on.
  static const Set<String> _settingsToggleTools = {
    'toggle_wifi',
    'toggle_mobile_data',
    'toggle_bluetooth',
    'toggle_airplane_mode',
    'toggle_location',
  };

  /// Classify one tool call. [currentPackage] is the foreground app from
  /// the last screen read, used to spot banking/UPI contexts.
  /// [targetLabel] is the resolved on-screen label of a tap target
  /// (element text/contentDescription from the last screen tree), so
  /// tapping "Pay Now" by elementId or coordinates is classified by
  /// what is actually tapped, not only by the model's query text.
  /// [targetResolved] is false when an elementId tap could not be
  /// matched to the last screen tree.
  static SafetyDecision classify(
    String toolName,
    Map<String, dynamic> args, {
    String currentPackage = '',
    String targetLabel = '',
    bool targetResolved = true,
  }) {
    final summary = describe(toolName, args);
    SafetyDecision decision(
      ActionTier tier,
      String reason, {
      bool alwaysConfirm = false,
      SafetyCategory category = SafetyCategory.system,
    }) => SafetyDecision(
      toolName: toolName,
      tier: tier,
      reason: reason,
      summary: summary,
      alwaysConfirm: alwaysConfirm,
      category: category,
    );

    final inFinancialApp = _financialPattern.hasMatch(currentPackage);

    switch (toolName) {
      case 'tap_element':
        final query = args['query']?.toString() ?? '';
        final label = '$query $targetLabel';
        if (_blockedTapPattern.hasMatch(label)) {
          return decision(
            ActionTier.blocked,
            'Rose never completes payments or destructive account/device '
            'actions herself. The user does this step manually.',
          );
        }
        if (inFinancialApp) {
          return decision(
            ActionTier.confirm,
            'This tap is inside a banking/UPI app.',
            alwaysConfirm: true,
          );
        }
        if (_confirmTapPattern.hasMatch(label)) {
          return decision(
            ActionTier.confirm,
            'This tap sends, deletes, grants or confirms something.',
            category: SafetyCategory.send,
          );
        }
        if (!targetResolved && query.trim().isEmpty) {
          return decision(
            ActionTier.confirm,
            'Rose could not verify what this element tap will press '
            '(not in the last screen read), so it asks first.',
          );
        }
        return decision(ActionTier.safe, 'Ordinary in-app navigation tap.');

      case 'tap_coordinates':
        if (_blockedTapPattern.hasMatch(targetLabel)) {
          return decision(
            ActionTier.blocked,
            'Rose never completes payments or destructive account/device '
            'actions herself. The user does this step manually.',
          );
        }
        if (inFinancialApp) {
          return decision(
            ActionTier.confirm,
            'This tap is inside a banking/UPI app.',
            alwaysConfirm: true,
          );
        }
        if (_confirmTapPattern.hasMatch(targetLabel)) {
          return decision(
            ActionTier.confirm,
            'This tap sends, deletes, grants or confirms something.',
            category: SafetyCategory.send,
          );
        }
        return decision(ActionTier.safe, 'Ordinary in-app navigation tap.');

      case 'type_text':
        final text = args['text']?.toString() ?? '';
        final query = args['query']?.toString() ?? '';
        final looksLikeCode =
            _bareCodePattern.hasMatch(text.trim()) &&
            (inFinancialApp ||
                RegExp(
                  r'\b(otp|pin|code|password)\b',
                  caseSensitive: false,
                ).hasMatch(query));
        if (looksLikeCode || _otpInTextPattern.hasMatch(text)) {
          return decision(
            ActionTier.blocked,
            'Rose never types OTPs, UPI PINs or passwords. '
            'The user enters codes manually.',
          );
        }
        if (inFinancialApp) {
          return decision(
            ActionTier.confirm,
            'This typing is inside a banking/UPI app.',
            alwaysConfirm: true,
          );
        }
        if (args['submit'] == true) {
          return decision(
            ActionTier.confirm,
            'Typing with submit sends the text immediately.',
            category: SafetyCategory.send,
          );
        }
        return decision(ActionTier.safe, 'Typing into a field, not sent yet.');

      case 'press_system_key':
        final key = (args['key']?.toString() ?? '').toLowerCase();
        if (key.contains('power') || key.contains('lock')) {
          return decision(
            ActionTier.confirm,
            'This changes the phone lock/power state.',
          );
        }
        return decision(ActionTier.safe, 'Navigation key press.');

      case 'open_app':
        final app = args['app']?.toString() ?? '';
        if (_financialPattern.hasMatch(app)) {
          return decision(
            ActionTier.confirm,
            'Opening a banking/UPI app. The biometric gate still applies '
            'inside it.',
            alwaysConfirm: true,
          );
        }
        return decision(ActionTier.safe, 'Opening an app.');

      case 'open_url':
        return decision(
          ActionTier.confirm,
          'Opening an external link can land on phishing or download pages.',
          category: SafetyCategory.settings,
        );

      case 'open_system_settings':
        final section = (args['section']?.toString() ?? '').toLowerCase();
        if (RegExp(
          r'(security|accessibility|device.?admin|vpn|privacy|biometric)',
        ).hasMatch(section)) {
          return decision(
            ActionTier.confirm,
            'Opening a security-sensitive settings section.',
            alwaysConfirm: true,
          );
        }
        return decision(ActionTier.safe, 'Opening a settings section.');

      case 'make_call':
        return decision(
          ActionTier.confirm,
          'Placing a phone call.',
          category: SafetyCategory.send,
        );

      case 'compose_message':
        return decision(
          ActionTier.confirm,
          'Sending a message to another person.',
          category: SafetyCategory.send,
        );

      case 'reply_to_notification':
        return decision(
          ActionTier.confirm,
          'Replying to a notification sends a message to another person.',
          category: SafetyCategory.send,
        );

      case 'delete_memory':
      case 'delete_reminder':
        return decision(
          ActionTier.confirm,
          'Deleting saved data cannot be undone.',
          category: SafetyCategory.delete,
        );

      case 'create_reminder_or_cron':
        if (args['autoExecute'] == true) {
          return decision(
            ActionTier.confirm,
            'This schedules an action that will run later by itself.',
            category: SafetyCategory.settings,
          );
        }
        return decision(ActionTier.safe, 'Creating a reminder.');

      case 'create_smart_routine':
        return decision(
          ActionTier.confirm,
          'This creates a routine that will act on its own later.',
          category: SafetyCategory.settings,
        );

      case 'force_stop_app':
        return decision(
          ActionTier.confirm,
          'Force-stopping an app can lose unsaved work in it.',
          category: SafetyCategory.settings,
        );

      case 'run_adb_shell':
        final command = args['command']?.toString() ?? '';
        if (_destructiveShellPattern.hasMatch(command)) {
          return decision(
            ActionTier.blocked,
            'This shell command is destructive or weakens device security.',
          );
        }
        return decision(
          ActionTier.confirm,
          'ADB shell commands can change almost anything on the phone.',
          alwaysConfirm: true,
        );

      case 'send_pc_command':
        final command = args['command']?.toString() ?? '';
        if (_destructiveShellPattern.hasMatch(command)) {
          return decision(
            ActionTier.blocked,
            'This PC command is destructive or weakens security.',
          );
        }
        return decision(
          ActionTier.confirm,
          'Running a command on the paired PC.',
          alwaysConfirm: true,
        );

      case 'xyz_run_command':
      case 'xyz_open_terminal':
        final xyzCommand =
            '${args['command']?.toString() ?? ''} ${args['agent']?.toString() ?? ''}';
        if (_gitPushPattern.hasMatch(xyzCommand)) {
          return decision(
            ActionTier.blocked,
            'Rose never runs git push herself. The user pushes manually '
            'after seeing the diff.',
          );
        }
        if (_xyzDestructivePattern.hasMatch(xyzCommand) ||
            _destructiveShellPattern.hasMatch(xyzCommand)) {
          return decision(
            ActionTier.blocked,
            'This Xyz.IDE command is destructive (delete/reset/shutdown).',
          );
        }
        return decision(
          ActionTier.confirm,
          'Running a command inside Xyz.IDE Linux on this phone.',
          alwaysConfirm: true,
        );

      case 'xyz_coding_job':
        return decision(
          ActionTier.confirm,
          'Starting a coding agent (${args['agent'] ?? ''}) inside '
          'Xyz.IDE. It will edit code in the workspace with '
          'skip-permissions, so the user approves the exact brief first.',
          alwaysConfirm: true,
        );

      case 'control_camera_vision':
        if (args['enabled'] == true) {
          return decision(
            ActionTier.confirm,
            'Turning the camera on streams what it sees to the model.',
            alwaysConfirm: true,
          );
        }
        return decision(ActionTier.safe, 'Turning camera vision off.');

      default:
        if (_settingsToggleTools.contains(toolName)) {
          return decision(
            ActionTier.confirm,
            'Changing a connectivity/location setting.',
            category: SafetyCategory.settings,
          );
        }
        if (_safeTools.contains(toolName)) {
          return decision(ActionTier.safe, 'Read-only or easily reversible.');
        }
        // Default deny: a tool the safety layer does not know about does
        // not run until it is classified here.
        return decision(
          ActionTier.blocked,
          'Unknown tool "$toolName" is not classified in the safety tiers, '
          'so it does not run.',
        );
    }
  }

  /// One-line, human-readable description of the action for the confirm
  /// card and the action log.
  static String describe(String toolName, Map<String, dynamic> args) {
    String arg(String key) => (args[key]?.toString() ?? '').trim();
    String clip(String value, [int max = 140]) =>
        value.length <= max ? value : '${value.substring(0, max)}...';
    String onOff(String key) => args[key] == true ? 'ON' : 'OFF';

    switch (toolName) {
      case 'reply_to_notification':
        return 'Reply to notification: "${clip(arg('replyText'))}"';
      case 'compose_message':
        return 'Send ${arg('channel')} message to ${arg('recipient')}: '
            '"${clip(arg('message'))}"';
      case 'make_call':
        return 'Call ${arg('target')}';
      case 'delete_memory':
        return 'Delete memory #${arg('id')}';
      case 'delete_reminder':
        return 'Delete reminder #${arg('id')}';
      case 'run_adb_shell':
        return 'Run ADB shell command: ${clip(arg('command'))}';
      case 'xyz_run_command':
        return 'Xyz.IDE me command chalao: ${clip(arg('command'))}';
      case 'xyz_coding_job':
        return 'Coding job (${arg('agent')}): ${clip(arg('prompt'), 200)}';
      case 'xyz_open_terminal':
        return 'Xyz.IDE terminal kholo'
            '${arg('agent').isNotEmpty ? ' (${arg('agent')})' : ''}'
            '${arg('command').isNotEmpty ? ': ${clip(arg('command'))}' : ''}';
      case 'send_pc_command':
        return 'Run PC command (${arg('action')}): ${clip(arg('command'))}';
      case 'open_app':
        return 'Open app: ${arg('app')}';
      case 'open_url':
        return 'Open link: ${clip(arg('url'))}';
      case 'open_system_settings':
        return 'Open system settings: ${arg('section')}';
      case 'tap_element':
        return 'Tap "${clip(arg('query').isNotEmpty ? arg('query') : arg('elementId'))}"';
      case 'type_text':
        return 'Type and send: "${clip(arg('text'))}"';
      case 'force_stop_app':
        return 'Force-stop app: ${arg('app')}';
      case 'control_camera_vision':
        return 'Turn camera vision ${onOff('enabled')} '
            '(${arg('facing').isEmpty ? 'back' : arg('facing')} camera)';
      case 'toggle_wifi':
        return 'Turn Wi-Fi ${onOff('enabled')}';
      case 'toggle_mobile_data':
        return 'Turn mobile data ${onOff('enabled')}';
      case 'toggle_bluetooth':
        return 'Turn Bluetooth ${onOff('enabled')}';
      case 'toggle_airplane_mode':
        return 'Turn airplane mode ${onOff('enabled')}';
      case 'toggle_location':
        return 'Turn location ${onOff('enabled')}';
      case 'create_reminder_or_cron':
        return 'Schedule auto-action: ${clip(arg('instruction'))}';
      case 'create_smart_routine':
        return 'Create routine "${arg('title')}": ${clip(arg('instruction'))}';
      default:
        final parts = args.entries
            .where((e) => !e.key.startsWith('_'))
            .map((e) => '${e.key}=${clip(e.value.toString(), 60)}')
            .join(', ');
        return parts.isEmpty ? toolName : '$toolName ($parts)';
    }
  }
}
