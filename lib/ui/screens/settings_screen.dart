import 'package:material_ui/material_ui.dart';

import '../../models/agent_models.dart';
import '../../services/action_safety.dart';
import '../../state/agent_controller.dart';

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

  @override
  void initState() {
    super.initState();
    _apiKeyCtrl = TextEditingController(
      text: widget.controller.settings.apiKey,
    );
    _customModelCtrl = TextEditingController(
      text: widget.controller.settings.modelId,
    );
    _inceptionKeyCtrl = TextEditingController(
      text: widget.controller.settings.inceptionApiKey,
    );
    _tavilyKeyCtrl = TextEditingController(
      text: widget.controller.settings.tavilyApiKey,
    );
    _pcUrlCtrl = TextEditingController(
      text: widget.controller.settings.pcBridgeUrl,
    );
    _pcTokenCtrl = TextEditingController(
      text: widget.controller.settings.pcBridgeToken,
    );
  }

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _customModelCtrl.dispose();
    _inceptionKeyCtrl.dispose();
    _tavilyKeyCtrl.dispose();
    _pcUrlCtrl.dispose();
    _pcTokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _saveApiKey() async {
    final s = widget.controller.settings.copyWith(
      apiKey: _apiKeyCtrl.text.trim(),
      modelId: _customModelCtrl.text.trim().isEmpty
          ? widget.controller.settings.modelId
          : _customModelCtrl.text.trim(),
      inceptionApiKey: _inceptionKeyCtrl.text.trim(),
      tavilyApiKey: _tavilyKeyCtrl.text.trim(),
      pcBridgeUrl: _pcUrlCtrl.text.trim(),
      pcBridgeToken: _pcTokenCtrl.text.trim(),
    );
    await widget.controller.updateSettings(s);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Settings saved')));
  }

  Future<void> _selectSafetyMode(
    AgentController c,
    AgentSettings s,
    SafetyMode mode,
  ) async {
    if (mode == SafetyMode.fullAccess &&
        s.safetyMode != SafetyMode.fullAccess) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Turn on Full Access?'),
          content: const Text(
            'In Full Access, Rose will send messages, '
            'make calls, delete things and change settings without a confirm card.\n\n'
            'These will still always stay ON: payment/OTP block, biometric '
            'gate on banking apps, prompt-injection guard and action log.\n\n'
            'If something goes wrong by mistake, the responsibility is yours. Are you sure?',
            style: TextStyle(height: 1.4),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text('Yes, give Full Access'),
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
            'You decide how much Rose asks before acting. '
            'Payment/OTP block, biometric gate and injection guard are ON in every mode.',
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
          title: const Text('Ask before message/call'),
          subtitle: const Text(
            'Applies in Balanced mode',
            style: TextStyle(fontSize: 12),
          ),
          value: s.confirmSendMessages,
          onChanged: balanced
              ? (v) => c.updateSettings(s.copyWith(confirmSendMessages: v))
              : null,
        ),
        SwitchListTile(
          title: const Text('Ask before deleting'),
          subtitle: const Text(
            'Applies in Balanced mode',
            style: TextStyle(fontSize: 12),
          ),
          value: s.confirmDeleteActions,
          onChanged: balanced
              ? (v) => c.updateSettings(s.copyWith(confirmDeleteActions: v))
              : null,
        ),
        SwitchListTile(
          title: const Text('Ask before changing settings'),
          subtitle: const Text(
            'Applies in Balanced mode',
            style: TextStyle(fontSize: 12),
          ),
          value: s.confirmSettingsChanges,
          onChanged: balanced
              ? (v) => c.updateSettings(s.copyWith(confirmSettingsChanges: v))
              : null,
        ),
      ],
    );
  }

  Widget _buildOfflineHinglishSection(AgentController c, AgentSettings s) {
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
            leading: Icon(Icons.offline_bolt_rounded, color: Color(0xFF38BDF8)),
            title: Text('Offline Hinglish Mode'),
            subtitle: Text(
              'When the internet is off, Rose runs on-device Hinglish commands: '
              'torch, alarm, timer, opening apps, battery, '
              'time, volume, reminder, morning brief. No API calls. '
              'Voice needs a Hindi offline voice pack on the phone; '
              'typing always works.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          SwitchListTile(
            title: const Text('Offline Hinglish ON'),
            subtitle: const Text(
              'Parse commands offline when there is no internet',
              style: TextStyle(fontSize: 12),
            ),
            value: s.offlineHinglishEnabled,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(offlineHinglishEnabled: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          SwitchListTile(
            title: const Text('Force offline (demo)'),
            subtitle: const Text(
              'Offline mode even with internet — for video demos',
              style: TextStyle(fontSize: 12),
            ),
            value: s.offlineForceMode,
            onChanged: s.offlineHinglishEnabled
                ? (v) => c.updateSettings(s.copyWith(offlineForceMode: v))
                : null,
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          SwitchListTile(
            title: const Text('Speak offline replies (TTS)'),
            subtitle: const Text(
              'Rose speaks replies in a Hindi voice (the phone TTS voice)',
              style: TextStyle(fontSize: 12),
            ),
            value: s.offlineTtsEnabled,
            onChanged: s.offlineHinglishEnabled
                ? (v) => c.updateSettings(s.copyWith(offlineTtsEnabled: v))
                : null,
          ),
        ],
      ),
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
              'Triages your morning notifications into a 30-second Hinglish '
              'brief: important first, creator alerts separate, promos aside. '
              'OTP/banking details are always masked.',
              style: TextStyle(fontSize: 12),
            ),
          ),
          SwitchListTile(
            title: const Text('Morning Brief ON'),
            subtitle: const Text(
              'Your brief will be ready daily at the set time',
              style: TextStyle(fontSize: 12),
            ),
            value: s.morningBriefEnabled,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(morningBriefEnabled: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          ListTile(
            leading: const Icon(Icons.alarm_rounded, color: Color(0xFF38BDF8)),
            title: const Text('Brief time'),
            subtitle: Text(
              briefTime.format(context),
              style: const TextStyle(fontSize: 12),
            ),
            trailing: const Icon(
              Icons.chevron_right_rounded,
              color: Color(0xFF64748B),
            ),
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
              'Keep YouTube, Fiverr, Gmail, WhatsApp/Instagram alerts '
              'at the top of creator alerts',
              style: TextStyle(fontSize: 12),
            ),
            value: s.morningBriefCreatorMode,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(morningBriefCreatorMode: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          SwitchListTile(
            title: const Text('Show promo notifications'),
            subtitle: const Text(
              'OFF = sale/offer notifications stay out of the brief; only a count is shown',
              style: TextStyle(fontSize: 12),
            ),
            value: s.morningBriefIncludePromo,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(morningBriefIncludePromo: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          SwitchListTile(
            title: const Text('Notification history (24 hours)'),
            subtitle: const Text(
              'Keep notifications in a capped on-phone history for the brief. '
              'Auto-deletes in 24 hours, OTP masked. '
              'Turning OFF clears the history right away.',
              style: TextStyle(fontSize: 12),
            ),
            value: s.notificationHistoryEnabled,
            onChanged: (v) =>
                c.updateSettings(s.copyWith(notificationHistoryEnabled: v)),
          ),
          const Divider(height: 1, color: Color(0xFF233044)),
          ListTile(
            leading: const Icon(
              Icons.delete_sweep_outlined,
              color: Color(0xFF94A3B8),
            ),
            title: const Text('Clear notification history'),
            subtitle: const Text(
              'Delete the saved brief history now',
              style: TextStyle(fontSize: 12),
            ),
            onTap: () async {
              final ok = await c.clearNotificationHistory();
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    ok
                        ? 'Notification history cleared'
                        : 'History could not be cleared — try again',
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
            'Gemini Live Configuration',
            style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Configure your Gemini API key, Live model and voice behavior.',
            style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8)),
          ),
          const SizedBox(height: 16),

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
                      icon: Icon(
                        _obscureKey
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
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
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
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
                      .map(
                        (m) => DropdownMenuItem(
                          value: m,
                          child: Text(m, overflow: TextOverflow.ellipsis),
                        ),
                      )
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
                  initialValue:
                      AgentSettings.availableVoices.contains(s.voiceName)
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
                  initialValue:
                      AgentSettings.languageModes.contains(s.languageMode)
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

          const SizedBox(height: 14),

          // Inception Labs Mercury (Non-Voice & Background LLM)
          Material(
            color: const Color(0xFF131A2B),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFF283548)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Inception Labs Mercury (Non-Voice & Background)',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'When voice is not needed (typed commands & background cron tasks), the fast Mercury dLLM will be used.',
                    style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                  ),
                  const SizedBox(height: 10),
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
                        icon: Icon(
                          _obscureIncKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _obscureIncKey = !_obscureIncKey),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  DropdownButtonFormField<String>(
                    initialValue:
                        c.availableInceptionModels.contains(s.inceptionModelId)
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
                    initialValue:
                        AgentSettings.reasoningEfforts.contains(
                          s.mercuryReasoningEffort,
                        )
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
                        .map(
                          (e) => DropdownMenuItem(
                            value: e,
                            child: Text(
                              e == 'high'
                                  ? 'high (Best for Deep Research & Heavy Tasks)'
                                  : e,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: (val) {
                      if (val != null) {
                        c.updateSettings(
                          s.copyWith(mercuryReasoningEffort: val),
                        );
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
                        icon: Icon(
                          _obscureTavilyKey
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(
                          () => _obscureTavilyKey = !_obscureTavilyKey,
                        ),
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
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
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
                    title: const Text(
                      'Use Mercury for Non-Voice & Cron Tasks',
                      style: TextStyle(fontSize: 13.5),
                    ),
                    value: s.useInceptionForNonVoice,
                    onChanged: (v) => c.updateSettings(
                      s.copyWith(useInceptionForNonVoice: v),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Auto-Triage Notifications',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: const Text(
                      'Scan incoming alerts and handle important details or saved rules',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    value: s.mercuryAutoNotifications,
                    onChanged: (v) => c.updateSettings(
                      s.copyWith(mercuryAutoNotifications: v),
                    ),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Auto-Extract Session Memories',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: const Text(
                      'Automatically save preferences and facts to memory when a session ends',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    value: s.mercuryAutoMemory,
                    onChanged: (v) =>
                        c.updateSettings(s.copyWith(mercuryAutoMemory: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Silent Unlock Queue Execution',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: const Text(
                      'Run queued cron jobs with Mercury on phone unlock, without opening the mic',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    value: s.mercurySilentUnlock,
                    onChanged: (v) =>
                        c.updateSettings(s.copyWith(mercurySilentUnlock: v)),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Auto Screen Popup Recovery',
                      style: TextStyle(fontSize: 13),
                    ),
                    subtitle: const Text(
                      'Dismiss blocking popups with headless Mercury when tap/type fails',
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

          _buildOfflineHinglishSection(c, s),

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
                    'Send screen frames to Gemini Live so the agent can see the UI',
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
                    'Stream a screen frame every ~1.8s, even while you scroll manually',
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
                    'Show agent status and a Stop button in other apps',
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
                    'Use loudspeaker + hardware echo cancellation',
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
                    'Keep the background standby engine ON (for 2s cron checks and instant wake)',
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
                    'ONNX openWakeWord listener (say "Hey Rose" to start Voice without pressing a button)',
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
                            fontSize: 11.5,
                            color: Color(0xFF94A3B8),
                          ),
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
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  (c.permissions.batteryUnrestricted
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
                        'Allow High Background Power & Autostart so Vivo/Android does not turn off the mic and wake word when the screen is off.',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  c.openPermissionSettings('high_power'),
                              icon: const Icon(Icons.bolt_rounded, size: 16),
                              label: const Text(
                                'Allow High Power',
                                style: TextStyle(fontSize: 12),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () =>
                                  c.openPermissionSettings('autostart'),
                              icon: const Icon(
                                Icons.restart_alt_rounded,
                                size: 16,
                              ),
                              label: const Text(
                                'Autostart / Battery',
                                style: TextStyle(fontSize: 12),
                              ),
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
                    'Confirm with Fingerprint/PIN before taps in GPay, PhonePe, Paytm or banking/UPI apps',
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
                    'Record Before/After mini thumbnails of every UI tap in the Actions tab',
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

          // Phone -> PC LAN Bridge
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
                  'Phone -> PC LAN Bridge (Optional)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Configure the endpoint to send commands to the PC Rose Agent over the same Wi-Fi or Tailscale.',
                  style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _pcUrlCtrl,
                  decoration: InputDecoration(
                    labelText: 'PC Bridge URL',
                    hintText: 'http://192.168.1.5:8765',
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
                    labelText: 'Bridge Auth Token (Optional)',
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
                        label: const Text('Save Bridge'),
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
                                      ? 'PC Bridge reachable!'
                                      : 'Bridge check: ${res['error']}',
                                ),
                              ),
                            );
                          }
                        },
                        icon: const Icon(
                          Icons.wifi_tethering_rounded,
                          size: 17,
                        ),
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
