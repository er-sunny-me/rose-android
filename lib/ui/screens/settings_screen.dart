import 'package:material_ui/material_ui.dart';
import '../../models/agent_models.dart';
import '../../services/action_safety.dart';
import '../../state/agent_controller.dart';
import '../widgets/provider_settings_card.dart';
import '../widgets/skills_card.dart';
import '../widgets/xyz_coding_card.dart';

class SettingsScreen extends StatefulWidget {
  final AgentController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _customModelCtrl;
  late final TextEditingController _inceptionKeyCtrl;
  late final TextEditingController _tavilyKeyCtrl;
  late final TextEditingController _pcUrlCtrl;
  late final TextEditingController _pcTokenCtrl;
  bool _obscureKey = true;
  bool _obscureIncKey = true;
  bool _obscureTavilyKey = true;

  // Last value synced from loaded settings per field. A field whose
  // text still equals its synced value has not been edited by the
  // user, so it is safe to refresh when settings finish loading.
  final Map<TextEditingController, String> _synced = {};

  List<(TextEditingController, String)> _fieldValues() {
    final s = widget.controller.settings;
    return [
      (_apiKeyCtrl, s.apiKey),
      (_customModelCtrl, s.modelId),
      (_inceptionKeyCtrl, s.inceptionApiKey),
      (_tavilyKeyCtrl, s.tavilyApiKey),
      (_pcUrlCtrl, s.pcBridgeUrl),
      (_pcTokenCtrl, s.pcBridgeToken),
    ];
  }

  void _syncFieldsFromSettings() {
    for (final (ctrl, value) in _fieldValues()) {
      if (ctrl.text == (_synced[ctrl] ?? '') && ctrl.text != value) {
        ctrl.text = value;
      }
      if (ctrl.text == value) _synced[ctrl] = value;
    }
  }

  @override
  void initState() {
    super.initState();
    _apiKeyCtrl = TextEditingController(text: widget.controller.settings.apiKey);
    _customModelCtrl =
        TextEditingController(text: widget.controller.settings.modelId);
    _inceptionKeyCtrl =
        TextEditingController(text: widget.controller.settings.inceptionApiKey);
    _tavilyKeyCtrl =
        TextEditingController(text: widget.controller.settings.tavilyApiKey);
    _pcUrlCtrl =
        TextEditingController(text: widget.controller.settings.pcBridgeUrl);
    _pcTokenCtrl =
        TextEditingController(text: widget.controller.settings.pcBridgeToken);
    for (final (ctrl, value) in _fieldValues()) {
      _synced[ctrl] = value;
    }
    // Settings load asynchronously; refresh untouched fields when
    // they arrive so saved keys never look empty (and get wiped).
    widget.controller.addListener(_syncFieldsFromSettings);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncFieldsFromSettings);
    _apiKeyCtrl.dispose();
    _customModelCtrl.dispose();
    _inceptionKeyCtrl.dispose();
    _tavilyKeyCtrl.dispose();
    _pcUrlCtrl.dispose();
    _pcTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveApiKey() async {
    final current = widget.controller.settings;
    String keepIfEmpty(String field, String existing) =>
        field.trim().isEmpty ? existing : field.trim();
    final s = current.copyWith(
      apiKey: keepIfEmpty(_apiKeyCtrl.text, current.apiKey),
      modelId: keepIfEmpty(_customModelCtrl.text, current.modelId),
      inceptionApiKey: keepIfEmpty(_inceptionKeyCtrl.text, current.inceptionApiKey),
      tavilyApiKey: keepIfEmpty(_tavilyKeyCtrl.text, current.tavilyApiKey),
      pcBridgeUrl: keepIfEmpty(_pcUrlCtrl.text, current.pcBridgeUrl),
      pcBridgeToken: keepIfEmpty(_pcTokenCtrl.text, current.pcBridgeToken),
    );
    await widget.controller.updateSettings(s);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Settings saved')),
    );
  }


  Future<void> _selectSafetyMode(
    AgentController c,
    AgentSettings s,
    SafetyMode mode,
  ) async {
    if (mode == SafetyMode.fullAccess && s.safetyMode != SafetyMode.fullAccess) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Full Access ON karein?'),
          content: const Text(
            'Full Access me Rose bina confirm card ke message bhejegi, '
            'call karegi, delete karegi aur settings badlegi.\n\n'
            'Phir bhi ye hamesha ON rahenge: payment/OTP block, banking '
            'apps par biometric gate, prompt-injection guard aur action log.\n\n'
            'Galti se kuch ho jaye to zimmedari aapki hogi. Pakka?',
            style: TextStyle(height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Haan, Full Access do'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    await c.updateSettings(s.copyWith(safetyMode: mode));
  }

  Widget _buildSafetyModeSection(AgentController c, AgentSettings s) {
    final balanced = s.safetyMode == SafetyMode.balanced;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const ListTile(
          leading: Icon(Icons.shield_rounded, color: Color(0xFF38BDF8)),
          title: Text('Safety Mode'),
          subtitle: Text(
            'Rose kitna poochhkar kaam kare, ye aap decide karo. '
            'Payment/OTP block, biometric gate aur injection guard har mode me ON hain.',
            style: TextStyle(fontSize: 12),
          ),
        ),
        for (final mode in SafetyMode.values)
          ListTile(
            leading: Icon(
              s.safetyMode == mode
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: s.safetyMode == mode
                  ? const Color(0xFF38BDF8)
                  : const Color(0xFF64748B),
            ),
            title: Text(mode.label),
            subtitle: Text(
              mode.description,
              style: const TextStyle(fontSize: 12),
            ),
            dense: true,
            onTap: () => _selectSafetyMode(c, s, mode),
          ),
        SwitchListTile(
          title: const Text('Message/call se pehle poochho'),
          subtitle: const Text(
            'Balanced mode me lagu',
            style: TextStyle(fontSize: 12),
          ),
          value: s.confirmSendMessages,
          onChanged: balanced
              ? (v) => c.updateSettings(s.copyWith(confirmSendMessages: v))
              : null,
        ),
        SwitchListTile(
          title: const Text('Delete se pehle poochho'),
          subtitle: const Text(
            'Balanced mode me lagu',
            style: TextStyle(fontSize: 12),
          ),
          value: s.confirmDeleteActions,
          onChanged: balanced
              ? (v) => c.updateSettings(s.copyWith(confirmDeleteActions: v))
              : null,
        ),
        SwitchListTile(
          title: const Text('Settings change se pehle poochho'),
          subtitle: const Text(
            'Balanced mode me lagu',
            style: TextStyle(fontSize: 12),
          ),
          value: s.confirmSettingsChanges,
          onChanged: balanced
              ? (v) =>
                  c.updateSettings(s.copyWith(confirmSettingsChanges: v))
              : null,
        ),
      ],
    );
  }


  Widget _buildMorningBriefSection(AgentController c, AgentSettings s) {
    final timeParts = s.morningBriefTime.split(':');
    final briefTime = TimeOfDay(
      hour: int.tryParse(timeParts.first) ?? 8,
      minute: timeParts.length > 1 ? int.tryParse(timeParts[1]) ?? 0 : 0,
    );
    return Material(
      color: const Color(0xFF131A2B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF283548)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          const ListTile(
            leading: Icon(Icons.wb_sunny_rounded, color: Color(0xFFFBBF24)),
            title: Text('Morning Brief'),
            subtitle: Text(
              'Subah notifications ka triage karke 30-second Hinglish '
              'brief: important pehle, creator alerts alag, promo side me. '
              'OTP/banking details hamesha masked.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          SwitchListTile(
            title: const Text('Morning Brief ON'),
            subtitle: const Text(
              'Roz set time par brief ready hoga',
              style: TextStyle(fontSize: 12),
            ),
            value: s.morningBriefEnabled,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(morningBriefEnabled: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          ListTile(
            leading: const Icon(Icons.alarm_rounded,
                color: Color(0xFF38BDF8)),
            title: const Text('Brief time'),
            subtitle: Text(
              briefTime.format(context),
              style: const TextStyle(fontSize: 12),
            ),
            trailing: const Icon(Icons.chevron_right_rounded,
                color: Color(0xFF64748B)),
            onTap: s.morningBriefEnabled
                ? () async {
                    final picked = await showTimePicker(
                      context: context,
                      initialTime: briefTime,
                    );
                    if (picked == null) return;
                    final hh = picked.hour.toString().padLeft(2, '0');
                    final mm = picked.minute.toString().padLeft(2, '0');
                    await c.updateSettings(
                      s.copyWith(morningBriefTime: '$hh:$mm'),
                    );
                  }
                : null,
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          SwitchListTile(
            title: const Text('Creator Mode'),
            subtitle: const Text(
              'YouTube, Fiverr, Gmail, WhatsApp/Instagram alerts ko '
              'creator alerts me upar rakho',
              style: TextStyle(fontSize: 12),
            ),
            value: s.morningBriefCreatorMode,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(morningBriefCreatorMode: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          SwitchListTile(
            title: const Text('Promo notifications dikhao'),
            subtitle: const Text(
              'OFF = sale/offer wale brief se bahar, sirf count dikhega',
              style: TextStyle(fontSize: 12),
            ),
            value: s.morningBriefIncludePromo,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(morningBriefIncludePromo: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          SwitchListTile(
            title: const Text('Notification history (24 ghante)'),
            subtitle: const Text(
              'Brief ke liye notifications phone par hi capped history '
              'me rakho. 24 ghante me auto-delete, OTP masked. '
              'OFF karte hi history clear ho jayegi.',
              style: TextStyle(fontSize: 12),
            ),
            value: s.notificationHistoryEnabled,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(notificationHistoryEnabled: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          ListTile(
            leading: const Icon(Icons.delete_sweep_outlined,
                color: Color(0xFF94A3B8)),
            title: const Text('Notification history clear karo'),
            subtitle: const Text(
              'Saved brief history abhi delete kar do',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () async {
              final ok = await c.clearNotificationHistory();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    ok
                        ? 'Notification history clear ho gayi'
                        : 'History clear nahi hui — dobara try karo',
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final s = c.settings;
    final models = c.availableModels;

    return SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            'Voice Provider',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Live voice kis provider se chale — Gemini Live, OpenAI '
            'Realtime ya Mercury Voice. Sirf chune hue provider ki '
            'settings neeche dikhti hain. Koi key field khali chhoda '
            'to purani saved key hi rahegi, mitegi nahi.',
            style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(height: 16),

          VoiceProviderCard(
            controller: c,
            geminiConfig: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [

          // API Key Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF131A2B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF283548)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Gemini API Key',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _apiKeyCtrl,
                  obscureText: _obscureKey,
                  decoration: InputDecoration(
                    hintText: 'AIza...',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined),
                      onPressed: () =>
                          setState(() => _obscureKey = !_obscureKey),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saveApiKey,
                        icon: const Icon(Icons.save_rounded, size: 18),
                        label: const Text('Save Key'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: c.isLoadingModels
                            ? null
                            : () async {
                                await _saveApiKey();
                                await c.fetchLiveModels();
                                if (mounted) {
                                  _customModelCtrl.text = c.settings.modelId;
                                }
                              },
                        icon: c.isLoadingModels
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.cloud_sync_rounded, size: 18),
                        label: const Text('Fetch Live Models'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // Model & Voice Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF131A2B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF283548)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Live API Model',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: models.contains(s.modelId) ? s.modelId : null,
                  isExpanded: true,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: models
                      .map((m) => DropdownMenuItem(
                            value: m,
                            child: Text(m, overflow: TextOverflow.ellipsis),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      _customModelCtrl.text = val;
                      c.updateSettings(s.copyWith(modelId: val));
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _customModelCtrl,
                  decoration: InputDecoration(
                    labelText: 'Or custom Live model ID',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  onSubmitted: (val) {
                    if (val.trim().isNotEmpty) {
                      c.updateSettings(s.copyWith(modelId: val.trim()));
                    }
                  },
                ),
                const SizedBox(height: 14),
                const Text(
                  'Agent Voice',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: AgentSettings.availableVoices.contains(s.voiceName)
                      ? s.voiceName
                      : AgentSettings.availableVoices.first,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: AgentSettings.availableVoices
                      .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      c.updateSettings(s.copyWith(voiceName: val));
                    }
                  },
                ),
                const SizedBox(height: 14),
                const Text(
                  'Language Preference',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: AgentSettings.languageModes.contains(s.languageMode)
                      ? s.languageMode
                      : AgentSettings.languageModes.first,
                  decoration: InputDecoration(
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: AgentSettings.languageModes
                      .map((l) => DropdownMenuItem(value: l, child: Text(l)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      c.updateSettings(s.copyWith(languageMode: val));
                    }
                  },
                ),
              ],
            ),
          ),

              ],
            ),
          ),

          const SizedBox(height: 14),

          ProviderSettingsCard(controller: c),

          const SizedBox(height: 14),

          // Inception Labs Mercury: jab koi aur provider chuna ho to
          // ye sirf ek band "Fallback: Mercury" line hai — key/model
          // fields tabhi dikhte hain jab Mercury khud chuna ho ya
          // user tap karke khole. Tavily (search) aur background
          // toggles bhi isi band section ke andar hain.
          Material(
            color: const Color(0xFF131A2B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFF283548)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Theme(
              data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
              child: ExpansionTile(
                key: ValueKey(
                  'mercury-fallback-${s.textProviderId.trim().isEmpty || s.textProviderId.trim() == 'inception'}',
                ),
                initiallyExpanded:
                    s.textProviderId.trim().isEmpty ||
                    s.textProviderId.trim() == 'inception',
                tilePadding: const EdgeInsets.symmetric(horizontal: 14),
                childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                expandedCrossAxisAlignment: CrossAxisAlignment.start,
                title: Text(
                  (s.textProviderId.trim().isEmpty ||
                          s.textProviderId.trim() == 'inception')
                      ? 'Inception Labs Mercury (Non-Voice & Background)'
                      : 'Fallback: Mercury',
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 14,
                  ),
                ),
                subtitle: Text(
                  (s.textProviderId.trim().isEmpty ||
                          s.textProviderId.trim() == 'inception')
                      ? 'Purana default text brain + fallback. Background toggles yahin se control hote hain.'
                      : 'Chuna hua provider fail ho to ye chalega · key/model ke liye tap karke kholo',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFF94A3B8),
                  ),
                ),
                children: [
                TextField(
                  controller: _inceptionKeyCtrl,
                  obscureText: _obscureIncKey,
                  decoration: InputDecoration(
                    labelText: 'Inception API Key',
                    hintText: 'inc_...',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureIncKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined),
                      onPressed: () =>
                          setState(() => _obscureIncKey = !_obscureIncKey),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: c.availableInceptionModels
                          .contains(s.inceptionModelId)
                      ? s.inceptionModelId
                      : null,
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Mercury Model',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: c.availableInceptionModels
                      .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      c.updateSettings(s.copyWith(inceptionModelId: val));
                    }
                  },
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue: AgentSettings.reasoningEfforts
                          .contains(s.mercuryReasoningEffort)
                      ? s.mercuryReasoningEffort
                      : 'high',
                  isExpanded: true,
                  decoration: InputDecoration(
                    labelText: 'Mercury Reasoning Effort',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  items: AgentSettings.reasoningEfforts
                      .map((e) => DropdownMenuItem(
                            value: e,
                            child: Text(e == 'high'
                                ? 'high (Best for Deep Research & Heavy Tasks)'
                                : e),
                          ))
                      .toList(),
                  onChanged: (val) {
                    if (val != null) {
                      c.updateSettings(s.copyWith(mercuryReasoningEffort: val));
                    }
                  },
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _tavilyKeyCtrl,
                  obscureText: _obscureTavilyKey,
                  decoration: InputDecoration(
                    labelText: 'Tavily API Key (Optional - Fallback Free DDG/Gemini)',
                    hintText: 'tvly-...',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                    suffixIcon: IconButton(
                      icon: Icon(_obscureTavilyKey
                          ? Icons.visibility_outlined
                          : Icons.visibility_off_outlined),
                      onPressed: () =>
                          setState(() => _obscureTavilyKey = !_obscureTavilyKey),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saveApiKey,
                        icon: const Icon(Icons.save_rounded, size: 17),
                        label: const Text('Save'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: c.isLoadingInceptionModels
                            ? null
                            : () async {
                                await _saveApiKey();
                                await c.fetchInceptionModels();
                              },
                        icon: c.isLoadingInceptionModels
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.cloud_sync_rounded, size: 17),
                        label: const Text('Fetch Models'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Use Mercury for Non-Voice & Cron Tasks',
                      style: TextStyle(fontSize: 13.5)),
                  value: s.useInceptionForNonVoice,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(useInceptionForNonVoice: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-Triage Notifications',
                      style: TextStyle(fontSize: 13)),
                  subtitle: const Text(
                    'Incoming alerts scan karke important details ya saved rules handle karein',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: s.mercuryAutoNotifications,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(mercuryAutoNotifications: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-Extract Session Memories',
                      style: TextStyle(fontSize: 13)),
                  subtitle: const Text(
                    'Session end hone par preferences aur facts khud memory mein save karein',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: s.mercuryAutoMemory,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(mercuryAutoMemory: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Silent Unlock Queue Execution',
                      style: TextStyle(fontSize: 13)),
                  subtitle: const Text(
                    'Phone unlock par bina mic khole Mercury se queued cron run karein',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: s.mercurySilentUnlock,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(mercurySilentUnlock: v)),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto Screen Popup Recovery',
                      style: TextStyle(fontSize: 13)),
                  subtitle: const Text(
                    'Tap/type fail hone par headless Mercury se blocking popups dismiss karein',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: s.mercuryPopupRecovery,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(mercuryPopupRecovery: v)),
                ),
                ],
              ),
            ),
          ),

          const SizedBox(height: 14),

          _buildMorningBriefSection(c, s),

          const SizedBox(height: 14),

          const XyzCodingCard(),

          const SizedBox(height: 14),

          const SkillsCard(),

          const SizedBox(height: 14),

          // Behavior toggles
          Material(
            color: const Color(0xFF131A2B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFF283548)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                SwitchListTile(
                  title: const Text('Screen Vision (Screenshots)'),
                  subtitle: const Text(
                    'Screen frames Gemini Live ko bheje taaki agent UI dekh sake',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.sendScreenshots,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(sendScreenshots: v)),
                ),
                const Divider(height: 1, color: Color(0xFF233044)),
                SwitchListTile(
                  title: const Text('Continuous Screen Stream (1.8s)'),
                  subtitle: const Text(
                    'Haath se scroll karne par bhi har ~1.8s mein screen frame stream karein',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.continuousScreenStream,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(continuousScreenStream: v)),
                ),
                const Divider(height: 1, color: Color(0xFF233044)),
                SwitchListTile(
                  title: const Text('Floating Overlay HUD'),
                  subtitle: const Text(
                    'Doosre apps mein agent status aur Stop button dikhaye',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.showFloatingOverlay,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(showFloatingOverlay: v)),
                ),
                const Divider(height: 1, color: Color(0xFF233044)),
                SwitchListTile(
                  title: const Text('Hands-Free Speakerphone'),
                  subtitle: const Text(
                    'Loudspeaker + hardware echo cancellation use karein',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.speakerphone,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(speakerphone: v)),
                ),
                const Divider(height: 1, color: Color(0xFF233044)),
                _buildSafetyModeSection(c, s),
                const Divider(height: 1, color: Color(0xFF233044)),
                SwitchListTile(
                  title: const Text('Keep Alive in Background'),
                  subtitle: const Text(
                    'Background standby engine ON rakhein (2s cron checks aur instant wake ke liye)',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.keepAliveInBackground,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(keepAliveInBackground: v)),
                ),
                const Divider(height: 1, color: Color(0xFF233044)),
                SwitchListTile(
                  title: const Text('Offline Wake Word ("Hey Rose")'),
                  subtitle: const Text(
                    'ONNX openWakeWord listener ("Hey Rose" bolte hi bina button dabaye Voice start)',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.wakeWordEnabled,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(wakeWordEnabled: v)),
                ),
                if (s.wakeWordEnabled)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Wake Sensitivity Threshold: ${s.wakeWordThreshold.toStringAsFixed(2)}',
                          style: const TextStyle(
                              fontSize: 11.5, color: Color(0xFF94A3B8)),
                        ),
                        Slider(
                          value: s.wakeWordThreshold.clamp(0.20, 0.85),
                          min: 0.20,
                          max: 0.85,
                          divisions: 13,
                          label: s.wakeWordThreshold.toStringAsFixed(2),
                          onChanged: (v) => c.updateSettings(
                            s.copyWith(wakeWordThreshold: v),
                          ),
                        ),
                      ],
                    ),
                  ),
                const Divider(height: 1, color: Color(0xFF233044)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                              'Autostart & High Background Power',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: (c.permissions.batteryUnrestricted
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B))
                                  .withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              c.permissions.batteryUnrestricted
                                  ? 'Unrestricted ON'
                                  : 'Allow Needed',
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: c.permissions.batteryUnrestricted
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFFFBBF24),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Screen off hone par Vivo/Android mic aur wake word band na kare, iske liye High Background Power & Autostart allow karein.',
                        style: TextStyle(fontSize: 11.5, color: Color(0xFF94A3B8)),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  c.openPermissionSettings('high_power'),
                              icon: const Icon(Icons.bolt_rounded, size: 16),
                              label: const Text('Allow High Power',
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  c.openPermissionSettings('autostart'),
                              icon: const Icon(Icons.restart_alt_rounded,
                                  size: 16),
                              label: const Text('Autostart / Battery',
                                  style: TextStyle(fontSize: 12)),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Color(0xFF233044)),
                SwitchListTile(
                  title: const Text('UPI & Banking Biometric Gate'),
                  subtitle: const Text(
                    'GPay, PhonePe, Paytm, ya banking/UPI tap se pehle Fingerprint/PIN confirm karein',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.biometricUpiGate,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(biometricUpiGate: v)),
                ),
                const Divider(height: 1, color: Color(0xFF233044)),
                SwitchListTile(
                  title: const Text('Action Timeline Screenshots'),
                  subtitle: const Text(
                    'Actions tab mein har UI tap ke Before/After mini thumbnails record karein',
                    style: TextStyle(fontSize: 12),
                  ),
                  value: s.captureActionTimeline,
                  onChanged: (v) =>
                      c.updateSettings(s.copyWith(captureActionTimeline: v)),
                ),
              ],
            ),
          ),

          const SizedBox(height: 14),

          // PC Agent Link (Tailscale)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFF131A2B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFF283548)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'PC Agent Link - Tailscale (Optional)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Phone wali Rose PC wali Rose ko Tailscale par task/message bhej sakegi. PC par Settings -> Agent Link ON karke token generate karein, phir yahan PC ka Tailscale IP aur wahi token daalein. Phone par Tailscale app connected hona chahiye.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pcUrlCtrl,
                  decoration: InputDecoration(
                    labelText: 'PC Tailscale IP / naam',
                    hintText: '100.117.140.80 ya xyz.tailnet.ts.net',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: _pcTokenCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: 'Pairing Token',
                    filled: true,
                    fillColor: const Color(0xFF0B0F19),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saveApiKey,
                        icon: const Icon(Icons.save_rounded, size: 17),
                        label: const Text('Save Agent Link'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () async {
                          await _saveApiKey();
                          final res = await c.testPcBridge();
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  res['ok'] == true
                                      ? (res['message']?.toString() ??
                                          'PC agent mil gaya!')
                                      : 'Agent Link check: ${res['error']}',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(Icons.wifi_tethering_rounded, size: 17),
                        label: const Text('Test PC Link'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

        ],
      ),
    );
  }
}
