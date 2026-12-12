import 'package:material_ui/material_ui.dart';

import '../../models/agent_models.dart';
import '../../services/text_provider.dart';
import '../../state/agent_controller.dart';

const _card = Color(0xFF131A2B);
const _field = Color(0xFF0B0F19);
const _border = Color(0xFF283548);
const _accent = Color(0xFF38BDF8);
const _muted = Color(0xFF94A3B8);
const _green = Color(0xFF34D399);
const _amber = Color(0xFFFBBF24);

InputDecoration _dec(String label, {String? hint, Widget? suffix}) {
  return InputDecoration(
    labelText: label,
    hintText: hint,
    filled: true,
    fillColor: _field,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
    suffixIcon: suffix,
  );
}

Widget _cardShell({required Widget child}) {
  return Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      color: _card,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: _border),
    ),
    child: child,
  );
}

Widget _badge(String text, Color color) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(10),
    ),
    child: Text(
      text,
      style: TextStyle(
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        color: color,
      ),
    ),
  );
}

/// Text-provider picker: sirf chuna hua provider ek row me dikhta
/// hai; row par tap karne se bottom sheet me poori list khulti hai
/// (purana Mercury default, 5 presets, Custom). Neeche sirf chune
/// hue provider ka editor (key/model/test) rehta hai.
/// Keys are masked and saved into the Android Keystore secret set;
/// an empty key field on save keeps the old key (never wipes).
class ProviderSettingsCard extends StatefulWidget {
  final AgentController controller;
  const ProviderSettingsCard({super.key, required this.controller});

  @override
  State<ProviderSettingsCard> createState() => _ProviderSettingsCardState();
}

class _ProviderSettingsCardState extends State<ProviderSettingsCard> {
  final _nvidiaKey = TextEditingController();
  final _openRouterKey = TextEditingController();
  final _cloudflareKey = TextEditingController();
  final _cloudflareAccount = TextEditingController();
  final _zAiKey = TextEditingController();
  final _customKey = TextEditingController();
  final _customBase = TextEditingController();
  final _customModel = TextEditingController();
  final _model = TextEditingController();

  final Map<TextEditingController, String> _synced = {};
  final Set<TextEditingController> _shown = {};
  String _modelForId = '';
  bool _busy = false;
  String? _testMessage;
  bool _testOk = false;
  List<String> _fetchedModels = const [];

  AgentSettings get _s => widget.controller.settings;

  String get _selectedId {
    final id = _s.textProviderId.trim();
    if (id == 'custom' || textProviderPresets.any((p) => p.id == id)) {
      return id;
    }
    return 'inception';
  }

  TextProviderPreset get _selectedPreset => textProviderPresetById(_selectedId);

  String _modelFor(String id) {
    final saved = (_s.textProviderModels[id] ?? '').trim();
    if (saved.isNotEmpty) return saved;
    return textProviderPresetById(id).defaultModel;
  }

  List<(TextEditingController, String)> _fieldValues() => [
    (_nvidiaKey, _s.nvidiaApiKey),
    (_openRouterKey, _s.openRouterApiKey),
    (_cloudflareKey, _s.cloudflareApiKey),
    (_cloudflareAccount, _s.cloudflareAccountId),
    (_zAiKey, _s.zAiApiKey),
    (_customKey, _s.customProviderApiKey),
    (_customBase, _s.customProviderBaseUrl),
    (_customModel, _s.customProviderModel),
  ];

  void _syncFromSettings() {
    for (final (ctrl, value) in _fieldValues()) {
      if (ctrl.text == (_synced[ctrl] ?? '') && ctrl.text != value) {
        ctrl.text = value;
      }
      if (ctrl.text == value) _synced[ctrl] = value;
    }
    if (_modelForId == _selectedId && _model.text == (_synced[_model] ?? '')) {
      final value = _modelFor(_selectedId);
      if (_model.text != value) _model.text = value;
      _synced[_model] = _model.text;
    }
  }

  @override
  void initState() {
    super.initState();
    for (final (ctrl, value) in _fieldValues()) {
      ctrl.text = value;
      _synced[ctrl] = value;
    }
    _modelForId = _selectedId;
    _model.text = _modelFor(_selectedId);
    _synced[_model] = _model.text;
    widget.controller.addListener(_syncFromSettings);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncFromSettings);
    for (final c in [
      _nvidiaKey,
      _openRouterKey,
      _cloudflareKey,
      _cloudflareAccount,
      _zAiKey,
      _customKey,
      _customBase,
      _customModel,
      _model,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  String _keep(String field, String existing) =>
      field.trim().isEmpty ? existing : field.trim();

  /// Current draft as settings (empty key fields keep saved keys).
  AgentSettings _draft() {
    final models = Map<String, String>.from(_s.textProviderModels);
    if (_selectedId != 'custom' && _selectedId != 'inception') {
      final m = _model.text.trim();
      if (m.isNotEmpty) models[_selectedId] = m;
    }
    return _s.copyWith(
      nvidiaApiKey: _keep(_nvidiaKey.text, _s.nvidiaApiKey),
      openRouterApiKey: _keep(_openRouterKey.text, _s.openRouterApiKey),
      cloudflareApiKey: _keep(_cloudflareKey.text, _s.cloudflareApiKey),
      cloudflareAccountId: _keep(
        _cloudflareAccount.text,
        _s.cloudflareAccountId,
      ),
      zAiApiKey: _keep(_zAiKey.text, _s.zAiApiKey),
      customProviderApiKey: _keep(_customKey.text, _s.customProviderApiKey),
      customProviderBaseUrl: _customBase.text.trim(),
      customProviderModel: _customModel.text.trim(),
      textProviderModels: models,
    );
  }

  Future<void> _save({bool quiet = false}) async {
    await widget.controller.updateSettings(_draft());
    for (final (ctrl, value) in _fieldValues()) {
      _synced[ctrl] = ctrl.text == value ? value : _synced[ctrl] ?? '';
    }
    _synced[_model] = _model.text;
    if (!mounted || quiet) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('Provider settings saved')));
  }

  Future<void> _select(String id) async {
    setState(() {
      _testMessage = null;
      _fetchedModels = const [];
    });
    await widget.controller.updateSettings(_s.copyWith(textProviderId: id));
    if (!mounted) return;
    setState(() {
      _modelForId = id;
      _model.text = _modelFor(id);
      _synced[_model] = _model.text;
    });
  }

  Future<void> _test() async {
    setState(() {
      _busy = true;
      _testMessage = null;
    });
    await _save(quiet: true);
    final result = await testTextProviderConnection(
      resolveTextProvider(_draft()),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _testOk = result.ok;
      _testMessage = result.message;
    });
  }

  Future<void> _fetchModels() async {
    setState(() {
      _busy = true;
      _testMessage = null;
    });
    await _save(quiet: true);
    try {
      final models = await fetchTextProviderModels(
        resolveTextProvider(_draft()),
      );
      if (!mounted) return;
      setState(() {
        _fetchedModels = models;
        _testOk = models.isNotEmpty;
        _testMessage = models.isEmpty
            ? 'Provider ne koi model nahi diya — model naam khud likho.'
            : '${models.length} models mile — neeche se chuno.';
      });
    } on TextProviderException catch (e) {
      if (!mounted) return;
      setState(() {
        _testOk = false;
        _testMessage = e.message;
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _keySet(String id) => switch (id) {
    'inception' => _s.inceptionApiKey.trim().isNotEmpty,
    'gemini' => _s.apiKey.trim().isNotEmpty,
    'nvidia' => _s.nvidiaApiKey.trim().isNotEmpty,
    'openrouter' => _s.openRouterApiKey.trim().isNotEmpty,
    'cloudflare' => _s.cloudflareApiKey.trim().isNotEmpty,
    'zai' => _s.zAiApiKey.trim().isNotEmpty,
    _ => _s.customProviderApiKey.trim().isNotEmpty,
  };

  String _subtitleFor(TextProviderPreset preset) => switch (preset.id) {
    'inception' => 'Purana default · ${_s.inceptionModelId}',
    'custom' =>
      'Apna endpoint: base URL + key + model, '
          'format OpenAI / Anthropic / Gemini',
    _ => preset.freeLimit,
  };

  Widget _providerRow(
    TextProviderPreset preset, {
    String? subtitle,
    VoidCallback? onTap,
  }) {
    final selected = _selectedId == preset.id;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap ?? () => _select(preset.id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? _accent.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? _accent : _border.withValues(alpha: 0.6),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? _accent : _muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preset.label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                  if ((subtitle ?? preset.freeLimit).isNotEmpty)
                    Text(
                      subtitle ?? preset.freeLimit,
                      style: const TextStyle(fontSize: 11.5, color: _muted),
                    ),
                ],
              ),
            ),
            if (selected) _badge('Selected', _accent),
            if (!selected && _keySet(preset.id)) _badge('Key set', _green),
          ],
        ),
      ),
    );
  }

  /// Band haalat me sirf ye ek row dikhti hai — chuna hua provider.
  /// Tap karne par list khulti hai, warna screen par jagah nahi ghirti.
  Widget _selectedProviderRow() {
    final preset = _selectedPreset;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: _openProviderPicker,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: _accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _accent),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.radio_button_checked_rounded,
              size: 20,
              color: _accent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    preset.label,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (_subtitleFor(preset).isNotEmpty)
                    Text(
                      _subtitleFor(preset),
                      style: const TextStyle(fontSize: 11.5, color: _muted),
                    ),
                ],
              ),
            ),
            const Text(
              'Badlo',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: _accent,
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: _accent,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openProviderPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        Widget row(TextProviderPreset preset) => _providerRow(
          preset,
          subtitle: _subtitleFor(preset),
          onTap: () {
            Navigator.of(sheetContext).pop();
            _select(preset.id);
          },
        );
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'Provider chuno',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Chuna hua provider fail ho to Rose purane default '
                  '(Mercury) par gir kar bata degi.',
                  style: TextStyle(fontSize: 12, color: _muted, height: 1.4),
                ),
                const SizedBox(height: 12),
                row(legacyMercuryPreset),
                for (final preset in textProviderPresets) ...[
                  const SizedBox(height: 8),
                  row(preset),
                ],
                const SizedBox(height: 8),
                row(customTextProviderPreset),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _keyField(TextEditingController ctrl, String label, String hint) {
    final shown = _shown.contains(ctrl);
    return TextField(
      controller: ctrl,
      obscureText: !shown,
      autocorrect: false,
      enableSuggestions: false,
      decoration: _dec(
        label,
        hint: hint,
        suffix: IconButton(
          icon: Icon(
            shown ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          ),
          onPressed: () =>
              setState(() => shown ? _shown.remove(ctrl) : _shown.add(ctrl)),
        ),
      ),
    );
  }

  Widget _editor() {
    final preset = _selectedPreset;
    final children = <Widget>[];

    if (preset.id == 'inception') {
      children.add(
        const Text(
          'Ye purana default hai. Iski key/model neeche wale Mercury '
          'section me hai (band ho to tap karke kholo). Koi aur '
          'provider chuno to fail hone par Rose wapas isi default par '
          'aayegi aur bata degi.',
          style: TextStyle(fontSize: 12.5, color: _muted, height: 1.4),
        ),
      );
    } else {
      if (preset.note.isNotEmpty) {
        children.add(
          Text(
            preset.note,
            style: const TextStyle(fontSize: 12.5, color: _muted, height: 1.4),
          ),
        );
        children.add(const SizedBox(height: 10));
      }
      if (preset.keyUrl.isNotEmpty) {
        children.add(
          Row(
            children: [
              Expanded(
                child: Text(
                  'Key yahan se milegi: ${preset.keyUrl}',
                  style: const TextStyle(fontSize: 12, color: _accent),
                ),
              ),
              TextButton(
                onPressed: () =>
                    widget.controller.openExternalUrl(preset.keyUrl),
                child: const Text('Kholo'),
              ),
            ],
          ),
        );
        children.add(const SizedBox(height: 4));
      }

      if (preset.id == 'custom') {
        final format = textWireFormatFromName(_s.customProviderFormat);
        children.add(
          DropdownButtonFormField<String>(
            initialValue: format.id,
            isExpanded: true,
            decoration: _dec('Format'),
            items: [
              for (final f in TextWireFormat.values)
                DropdownMenuItem(value: f.id, child: Text(f.label)),
            ],
            onChanged: (v) {
              if (v != null) {
                widget.controller.updateSettings(
                  _s.copyWith(customProviderFormat: v),
                );
                setState(() => _fetchedModels = const []);
              }
            },
          ),
        );
        children.add(const SizedBox(height: 6));
        children.add(
          Text(
            format.toolNote,
            style: const TextStyle(fontSize: 11.5, color: _muted),
          ),
        );
        children.add(const SizedBox(height: 10));
        children.add(
          TextField(
            controller: _customBase,
            autocorrect: false,
            decoration: _dec(
              'Base URL',
              hint: switch (format) {
                TextWireFormat.openai => 'https://example.com/v1',
                TextWireFormat.anthropic => 'https://api.anthropic.com',
                TextWireFormat.gemini =>
                  'https://generativelanguage.googleapis.com/v1beta',
              },
            ),
          ),
        );
        children.add(const SizedBox(height: 10));
        children.add(_keyField(_customKey, 'API Key', preset.keyHint));
        children.add(const SizedBox(height: 10));
        children.add(
          TextField(
            controller: _customModel,
            autocorrect: false,
            decoration: _dec('Model naam', hint: 'model-id'),
          ),
        );
      } else {
        if (preset.id == 'cloudflare') {
          children.add(
            TextField(
              controller: _cloudflareAccount,
              autocorrect: false,
              decoration: _dec(
                'Cloudflare account_id',
                hint: 'dash.cloudflare.com par account home me dikhta hai',
              ),
            ),
          );
          children.add(const SizedBox(height: 10));
        }
        final keyCtrl = switch (preset.id) {
          'nvidia' => _nvidiaKey,
          'openrouter' => _openRouterKey,
          'cloudflare' => _cloudflareKey,
          'zai' => _zAiKey,
          _ => null, // gemini reuses the key above
        };
        if (keyCtrl != null) {
          children.add(
            _keyField(keyCtrl, '${preset.label} API Key', preset.keyHint),
          );
          children.add(const SizedBox(height: 10));
        }
        children.add(
          TextField(
            controller: _model,
            autocorrect: false,
            decoration: _dec('Model naam', hint: preset.defaultModel),
          ),
        );
        if (preset.suggestedModels.isNotEmpty) {
          children.add(const SizedBox(height: 8));
          children.add(
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final m in preset.suggestedModels)
                  ChoiceChip(
                    label: Text(m, style: const TextStyle(fontSize: 12)),
                    selected: _model.text.trim() == m,
                    onSelected: (_) => setState(() => _model.text = m),
                  ),
              ],
            ),
          );
        }
      }

      if (_fetchedModels.isNotEmpty) {
        children.add(const SizedBox(height: 10));
        children.add(
          DropdownButtonFormField<String>(
            isExpanded: true,
            decoration: _dec('Fetch kiye models me se chuno'),
            items: [
              for (final m in _fetchedModels.take(300))
                DropdownMenuItem(
                  value: m,
                  child: Text(m, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (v) {
              if (v == null) return;
              setState(() {
                if (_selectedId == 'custom') {
                  _customModel.text = v;
                } else {
                  _model.text = v;
                }
              });
            },
          ),
        );
      }
    }

    children.add(const SizedBox(height: 12));
    final canFetch =
        preset.id != 'inception' &&
        resolveTextProvider(_draft()).modelsUri != null;
    // Chhote labels + softWrap band: button text kabhi beech shabd
    // se nahi tootega (pehle "Test co nnectio n" ban raha tha).
    const buttonStyle = ButtonStyle(
      padding: WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 6, vertical: 10),
      ),
      minimumSize: WidgetStatePropertyAll(Size(0, 44)),
    );
    Widget buttonLabel(String text) => Text(
      text,
      softWrap: false,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
    children.add(
      Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              style: buttonStyle,
              onPressed: _busy ? null : () => _save(),
              icon: const Icon(Icons.save_rounded, size: 17),
              label: buttonLabel('Save'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              style: buttonStyle,
              onPressed: _busy ? null : _test,
              icon: _busy
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.network_check_rounded, size: 17),
              label: buttonLabel('Test'),
            ),
          ),
          if (canFetch) ...[
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                style: buttonStyle,
                onPressed: _busy ? null : _fetchModels,
                icon: const Icon(Icons.cloud_sync_rounded, size: 17),
                label: buttonLabel('Models'),
              ),
            ),
          ],
        ],
      ),
    );
    if (preset.id == 'custom' &&
        textWireFormatFromName(_s.customProviderFormat) !=
            TextWireFormat.openai) {
      children.add(const SizedBox(height: 6));
      children.add(
        const Text(
          'Is format me model list fetch support nahi hai — model naam '
          'khud likho, Test button se sach pata chalega.',
          style: TextStyle(fontSize: 11.5, color: _amber),
        ),
      );
    }
    if (_testMessage != null) {
      children.add(const SizedBox(height: 10));
      children.add(
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: (_testOk ? _green : _amber).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: (_testOk ? _green : _amber).withValues(alpha: 0.5),
            ),
          ),
          child: Text(
            _testMessage!,
            style: TextStyle(
              fontSize: 12.5,
              color: _testOk ? _green : _amber,
              height: 1.35,
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children,
    );
  }

  @override
  Widget build(BuildContext context) {
    return _cardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Text Provider (non-voice brain)',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 4),
          const Text(
            'Typed commands, background tasks aur auto-memory kis '
            'provider se chalein. Voice alag hai (neeche). Chuna hua '
            'provider fail ho to Rose purane default par gir kar bata '
            'degi. Key field khali chhoda to purani key hi rahegi.',
            style: TextStyle(fontSize: 12, color: _muted, height: 1.4),
          ),
          const SizedBox(height: 12),
          // Poori list direct nahi dikhti — sirf chuna hua provider.
          // Row par tap karne se list bottom sheet me khulti hai.
          _selectedProviderRow(),
          const SizedBox(height: 14),
          const Divider(height: 1, color: _border),
          const SizedBox(height: 12),
          Text(
            '${_selectedPreset.label} settings',
            style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
          ),
          const SizedBox(height: 10),
          _editor(),
        ],
      ),
    );
  }
}

/// Voice provider switch at the TOP of Settings: one row showing
/// the selected provider, tap opens the list (Gemini Live default,
/// OpenAI Realtime testing, Mercury Voice). Only the selected
/// provider's config shows below the row.
class VoiceProviderCard extends StatefulWidget {
  final AgentController controller;

  /// Gemini key/model/voice/language config, built by Settings
  /// (its text controllers live there). Shown only when Gemini
  /// Live is the selected voice provider.
  final Widget? geminiConfig;

  const VoiceProviderCard({
    super.key,
    required this.controller,
    this.geminiConfig,
  });

  @override
  State<VoiceProviderCard> createState() => _VoiceProviderCardState();
}

class _VoiceOption {
  final String id;
  final String title;
  final String subtitle;
  final bool testing;
  const _VoiceOption(this.id, this.title, this.subtitle, {this.testing = false});
}

const _voiceOptions = [
  _VoiceOption(
    'gemini',
    'Gemini Live',
    'Default · Gemini key + Live model, sabse tez live voice',
  ),
  _VoiceOption(
    'openai',
    'OpenAI Realtime',
    'Apni OpenAI key chahiye · live screen stream nahi',
    testing: true,
  ),
  _VoiceOption(
    'mercury',
    'Mercury Voice',
    '100M free tokens (one-time) se chalta hai; phone STT/TTS + Mercury brain',
    testing: true,
  ),
];

class _VoiceProviderCardState extends State<VoiceProviderCard> {
  final _openAiKey = TextEditingController();
  final _realtimeModel = TextEditingController();
  final _inceptionKey = TextEditingController();
  final _mercuryModel = TextEditingController();
  final Map<TextEditingController, String> _synced = {};
  bool _showOpenAiKey = false;
  bool _showInceptionKey = false;

  AgentSettings get _s => widget.controller.settings;

  String get _selectedId => switch (_s.voiceProviderId) {
    'openai' => 'openai',
    'mercury' => 'mercury',
    _ => 'gemini',
  };

  _VoiceOption get _selected =>
      _voiceOptions.firstWhere((o) => o.id == _selectedId);

  List<(TextEditingController, String)> _fieldValues() => [
    (_openAiKey, _s.openAiApiKey),
    (_realtimeModel, _s.openAiRealtimeModel),
    (_inceptionKey, _s.inceptionApiKey),
    (_mercuryModel, _s.mercuryVoiceModel),
  ];

  void _syncFromSettings() {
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
    for (final (ctrl, value) in _fieldValues()) {
      ctrl.text = value;
      _synced[ctrl] = value;
    }
    widget.controller.addListener(_syncFromSettings);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_syncFromSettings);
    _openAiKey.dispose();
    _realtimeModel.dispose();
    _inceptionKey.dispose();
    _mercuryModel.dispose();
    super.dispose();
  }

  String _keepIfEmpty(String field, String existing) =>
      field.trim().isEmpty ? existing : field.trim();

  Future<void> _saveOpenAi() async {
    await widget.controller.updateSettings(
      _s.copyWith(
        openAiApiKey: _keepIfEmpty(_openAiKey.text, _s.openAiApiKey),
        openAiRealtimeModel:
            _keepIfEmpty(_realtimeModel.text, _s.openAiRealtimeModel),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Voice provider settings saved')),
    );
  }

  Future<void> _saveMercury() async {
    await widget.controller.updateSettings(
      _s.copyWith(
        inceptionApiKey: _keepIfEmpty(_inceptionKey.text, _s.inceptionApiKey),
        mercuryVoiceModel:
            _keepIfEmpty(_mercuryModel.text, _s.mercuryVoiceModel),
      ),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Mercury Voice settings saved')),
    );
  }

  Widget _optionRow(_VoiceOption option, {required VoidCallback onTap}) {
    final selected = _selectedId == option.id;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
        decoration: BoxDecoration(
          color: selected
              ? _accent.withValues(alpha: 0.12)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? _accent : _border.withValues(alpha: 0.6),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 20,
              color: selected ? _accent : _muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          option.title,
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                      if (option.testing) ...[
                        const SizedBox(width: 8),
                        _badge('Testing phase', _amber),
                      ],
                    ],
                  ),
                  Text(
                    option.subtitle,
                    style: const TextStyle(fontSize: 11.5, color: _muted),
                  ),
                ],
              ),
            ),
            if (selected) _badge('Selected', _accent),
          ],
        ),
      ),
    );
  }

  /// Band haalat me sirf chuna hua provider ek row me; tap par list.
  Widget _selectedRow() {
    final option = _selected;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: _openPicker,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        decoration: BoxDecoration(
          color: _accent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _accent),
        ),
        child: Row(
          children: [
            const Icon(
              Icons.radio_button_checked_rounded,
              size: 20,
              color: _accent,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          option.title,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (option.testing) ...[
                        const SizedBox(width: 8),
                        _badge('Testing phase', _amber),
                      ],
                    ],
                  ),
                  Text(
                    option.subtitle,
                    style: const TextStyle(fontSize: 11.5, color: _muted),
                  ),
                ],
              ),
            ),
            const Text(
              'Badlo',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: _accent,
              ),
            ),
            const Icon(
              Icons.keyboard_arrow_down_rounded,
              size: 20,
              color: _accent,
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openPicker() async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: _card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Voice provider chuno',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15),
              ),
              const SizedBox(height: 4),
              const Text(
                'Agla voice session (orb ya Hey Rose) chune hue '
                'provider se chalega.',
                style: TextStyle(fontSize: 12, color: _muted, height: 1.4),
              ),
              const SizedBox(height: 12),
              for (final option in _voiceOptions) ...[
                _optionRow(
                  option,
                  onTap: () {
                    Navigator.of(sheetContext).pop();
                    widget.controller.updateSettings(
                      _s.copyWith(voiceProviderId: option.id),
                    );
                  },
                ),
                const SizedBox(height: 8),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _keyField(
    TextEditingController ctrl,
    String label,
    String hint,
    bool shown,
    VoidCallback toggle,
  ) {
    return TextField(
      controller: ctrl,
      obscureText: !shown,
      autocorrect: false,
      enableSuggestions: false,
      decoration: _dec(
        label,
        hint: hint,
        suffix: IconButton(
          icon: Icon(
            shown ? Icons.visibility_off_outlined : Icons.visibility_outlined,
          ),
          onPressed: toggle,
        ),
      ),
    );
  }

  Widget _openAiConfig() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Sach ye hai: ye abhi testing phase me hai — code + mock '
          'tests taiyaar hain, lekin asal key se live audio, '
          'barge-in aur tool flow abhi phone par verify nahi hue. '
          'Key hai to try karo; dikkat aaye to Gemini Live par '
          'wapas aa jao.',
          style: TextStyle(fontSize: 12.5, color: _amber, height: 1.4),
        ),
        const SizedBox(height: 10),
        _keyField(
          _openAiKey,
          'OpenAI API Key',
          'sk-...',
          _showOpenAiKey,
          () => setState(() => _showOpenAiKey = !_showOpenAiKey),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _realtimeModel,
          autocorrect: false,
          decoration: _dec('Realtime model', hint: 'gpt-realtime-2.1'),
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _saveOpenAi,
            icon: const Icon(Icons.save_rounded, size: 17),
            label: const Text('Save'),
          ),
        ),
      ],
    );
  }

  Widget _mercuryConfig() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Mercury khud text model hai — phone sunta hai (STT), '
          'Mercury sochta hai, phone bolta hai (TTS). 100M free '
          'tokens (one-time) se chalta hai, payment details nahi '
          'lagte. Turn-by-turn hai: Rose bol rahi ho tab beech me '
          'tokna (barge-in) nahi chalega.',
          style: TextStyle(fontSize: 12.5, color: _muted, height: 1.4),
        ),
        const SizedBox(height: 6),
        const Text(
          'Note: Inception API 28 Dec 2026 ke baad band ho sakta '
          'hai (docs).',
          style: TextStyle(fontSize: 12, color: _amber, height: 1.4),
        ),
        const SizedBox(height: 10),
        _keyField(
          _inceptionKey,
          'Inception API Key',
          'inc_...',
          _showInceptionKey,
          () => setState(() => _showInceptionKey = !_showInceptionKey),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _mercuryModel,
          autocorrect: false,
          decoration: _dec('Mercury Voice model', hint: 'mercury-voice'),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            for (final model in ['mercury-voice', 'mercury-3'])
              ChoiceChip(
                label: Text(model),
                selected: _mercuryModel.text.trim() == model,
                onSelected: (_) => setState(() => _mercuryModel.text = model),
              ),
          ],
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          initialValue: AgentSettings.reasoningEfforts
                  .contains(_s.mercuryReasoningEffort)
              ? _s.mercuryReasoningEffort
              : 'high',
          isExpanded: true,
          decoration: _dec('Mercury Reasoning Effort'),
          items: AgentSettings.reasoningEfforts
              .map((e) => DropdownMenuItem(value: e, child: Text(e)))
              .toList(),
          onChanged: (val) {
            if (val != null) {
              widget.controller.updateSettings(
                _s.copyWith(mercuryReasoningEffort: val),
              );
            }
          },
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _saveMercury,
            icon: const Icon(Icons.save_rounded, size: 17),
            label: const Text('Save'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return _cardShell(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Live Voice',
            style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
          ),
          const SizedBox(height: 12),
          _selectedRow(),
          const SizedBox(height: 14),
          const Divider(height: 1, color: _border),
          const SizedBox(height: 12),
          switch (_selectedId) {
            'openai' => _openAiConfig(),
            'mercury' => _mercuryConfig(),
            _ => widget.geminiConfig ??
                const Text(
                  'Gemini key + Live model settings yahin aati hain.',
                  style: TextStyle(fontSize: 12.5, color: _muted),
                ),
          },
        ],
      ),
    );
  }
}
