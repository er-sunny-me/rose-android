import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/action_safety.dart';
import '../../services/macro_recorder.dart';
import '../../state/agent_controller.dart';

/// Macros + Skills (Update 4): "Ek baar sikha do, Rose hamesha yaad
/// rakhegi." Record once (guided builder, or live click capture with
/// Accessibility), name it in Hinglish, then trigger by voice/text —
/// online or offline. Skills export/import as JSON text.
class MacrosScreen extends StatefulWidget {
  final AgentController controller;

  const MacrosScreen({super.key, required this.controller});

  @override
  State<MacrosScreen> createState() => _MacrosScreenState();
}

class _MacrosScreenState extends State<MacrosScreen> {
  AgentController get c => widget.controller;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _openBuilder({
    RoseMacro? existing,
    List<MacroStep>? steps,
  }) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => MacroBuilderScreen(
          controller: c,
          existing: existing,
          initialSteps: steps,
        ),
      ),
    );
    if (saved == true) {
      _snack('Macro save ho gaya — naam bolo, Rose chala degi.');
    }
  }

  Future<void> _toggleRecording() async {
    if (c.macroRecording) {
      final steps = await c.stopMacroRecording();
      if (!mounted) return;
      if (steps.isEmpty) {
        _snack(
          'Koi tap capture nahi hua. Accessibility on hai? '
          'Doosri app me kuch taps karke phir Stop dabao.',
        );
        return;
      }
      _snack('${steps.length} steps capture hue — naam dekar save karo.');
      await _openBuilder(steps: steps);
      return;
    }
    final error = await c.startMacroRecording();
    if (!mounted) return;
    if (error != null) {
      _snack(error);
      return;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('🔴 Recording ON hai'),
        content: const Text(
          'Ab doosri apps me jaakar apna kaam karo — Rose sirf taps ke '
          'element naam/id yaad rakhegi (typed text ya password kabhi '
          'nahi). Kaam ho jaye to Rose me wapas aakar "Recording roko" '
          'dabao.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Samajh gaya'),
          ),
        ],
      ),
    );
  }

  Future<void> _run(RoseMacro macro) async {
    if (macro.runCount == 0) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Pehli baar chal raha hai'),
          content: SingleChildScrollView(child: Text(macro.previewText())),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Ruko'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Chalao'),
            ),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }
    final result = await c.runRecordedMacro(macro);
    _snack(result.message);
  }

  Future<void> _preview(RoseMacro macro) => showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(macro.name),
      content: SingleChildScrollView(
        child: Text(
          'Trigger: ${macro.allTriggers.map((t) => '"$t"').join(', ')}\n\n'
          '${macro.previewText()}',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Band karo'),
        ),
        FilledButton(
          onPressed: () {
            Navigator.pop(ctx);
            _run(macro);
          },
          child: const Text('Chalao'),
        ),
      ],
    ),
  );

  Future<void> _export(RoseMacro macro) async {
    final json = macro.exportSkill();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Skill share karo: ${macro.name}'),
        content: SingleChildScrollView(
          child: SelectableText(
            json,
            style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Band karo'),
          ),
          FilledButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: json));
              if (ctx.mounted) Navigator.pop(ctx);
              _snack(
                'Skill copy ho gayi — WhatsApp/notes me paste karke bhejo.',
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy karo'),
          ),
        ],
      ),
    );
  }

  Future<void> _import() async {
    final textController = TextEditingController();
    final raw = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Skill import karo'),
        content: TextField(
          controller: textController,
          maxLines: 8,
          decoration: const InputDecoration(
            hintText: 'Dost ki bheji hui skill JSON yahan paste karo',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, textController.text),
            child: const Text('Check karo'),
          ),
        ],
      ),
    );
    if (raw == null || raw.trim().isEmpty || !mounted) return;
    RoseMacro parsed;
    try {
      parsed = RoseMacro.importSkill(raw, newId: c.newMacroId());
    } on FormatException catch (e) {
      _snack(e.message);
      return;
    }
    if (!mounted) return;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Skill save karun?'),
        content: SingleChildScrollView(
          child: Text(
            '${parsed.previewText()}\n\n'
            'Import hone par macro apne aap nahi chalega — '
            'chalana aapke haath me hai.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nahi'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Save karo'),
          ),
        ],
      ),
    );
    if (go != true) return;
    final errors = await c.saveRecordedMacro(parsed);
    _snack(
      errors.isEmpty
          ? '"${parsed.name}" skill save ho gayi.'
          : errors.join('\n'),
    );
  }

  Future<void> _delete(RoseMacro macro) async {
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('"${macro.name}" delete karun?'),
        content: const Text('Ye macro hamesha ke liye chala jayega.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nahi'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (go == true) {
      await c.deleteRecordedMacro(macro.id);
      _snack('"${macro.name}" delete ho gaya.');
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Macros & Skills'),
        actions: [
          IconButton(
            tooltip: 'Skill import karo',
            onPressed: _import,
            icon: const Icon(Icons.download_rounded),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final macros = c.recordedMacros;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
            children: [
              const Text(
                'Ek baar sikha do, Rose hamesha yaad rakhegi',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 4),
              const Text(
                'Macro banao, Hinglish naam do (jaise "mera video mode"), '
                'phir naam bolo — online ho ya airplane mode, Rose saare '
                'steps khud karegi.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 14),
              if (c.macroRecording)
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF450A0A),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFEF4444)),
                  ),
                  child: const Row(
                    children: [
                      Icon(
                        Icons.fiber_manual_record_rounded,
                        color: Color(0xFFF87171),
                        size: 18,
                      ),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Recording ON hai — doosri apps me taps karo, '
                          'phir yahan aakar roko.',
                          style: TextStyle(fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ),
              if (c.runningMacroId != null)
                Container(
                  padding: const EdgeInsets.all(12),
                  margin: const EdgeInsets.only(bottom: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131A2B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF38BDF8)),
                  ),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          c.macroProgress ?? 'Macro chal raha hai...',
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ),
                      TextButton(
                        onPressed: c.cancelRunningMacro,
                        child: const Text('Roko'),
                      ),
                    ],
                  ),
                ),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _openBuilder(),
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: const Text('Macro banao'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _toggleRecording,
                      icon: Icon(
                        c.macroRecording
                            ? Icons.stop_rounded
                            : Icons.fiber_manual_record_rounded,
                        size: 18,
                        color: c.macroRecording
                            ? const Color(0xFFF87171)
                            : null,
                      ),
                      label: Text(
                        c.macroRecording ? 'Recording roko' : 'Live record',
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (macros.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Text(
                    'Abhi koi macro nahi hai.\n'
                    '"Macro banao" se steps chuno, ya "Live record" dabakar '
                    'doosri app me kaam karke dikhao — Rose seekh legi.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13),
                  ),
                ),
              for (final macro in macros) _macroCard(macro),
            ],
          );
        },
      ),
    );
  }

  Widget _macroCard(RoseMacro macro) {
    final tier = macro.tier;
    final tierLabel = switch (tier) {
      ActionTier.safe => 'Safe',
      ActionTier.confirm => 'Confirm lagega',
      ActionTier.blocked => 'Blocked step hai',
    };
    final tierColor = switch (tier) {
      ActionTier.safe => const Color(0xFF34D399),
      ActionTier.confirm => const Color(0xFFFBBF24),
      ActionTier.blocked => const Color(0xFFF87171),
    };
    final running = c.runningMacroId == macro.id;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    macro.name,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (macro.isSample)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      'SAMPLE',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                PopupMenuButton<String>(
                  onSelected: (value) {
                    switch (value) {
                      case 'preview':
                        _preview(macro);
                      case 'edit':
                        _openBuilder(existing: macro);
                      case 'export':
                        _export(macro);
                      case 'delete':
                        _delete(macro);
                    }
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'preview', child: Text('Steps dekho')),
                    PopupMenuItem(value: 'edit', child: Text('Edit karo')),
                    PopupMenuItem(
                      value: 'export',
                      child: Text('Skill share karo'),
                    ),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              ],
            ),
            Text(
              'Bolo: ${macro.allTriggers.map((t) => '"$t"').join(' / ')}',
              style: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(Icons.list_rounded, size: 14, color: tierColor),
                const SizedBox(width: 4),
                Text(
                  '${macro.steps.length} steps • $tierLabel'
                  '${macro.runCount > 0 ? ' • ${macro.runCount} baar chala' : ''}',
                  style: TextStyle(fontSize: 11.5, color: tierColor),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: running || c.runningMacroId != null
                      ? null
                      : () => _run(macro),
                  icon: const Icon(Icons.play_arrow_rounded, size: 16),
                  label: Text(running ? 'Chal raha hai' : 'Chalao'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Guided macro builder: name + trigger phrases + ordered steps. Works
/// without Accessibility; live-recorded steps land here for naming.
class MacroBuilderScreen extends StatefulWidget {
  final AgentController controller;
  final RoseMacro? existing;
  final List<MacroStep>? initialSteps;

  const MacroBuilderScreen({
    super.key,
    required this.controller,
    this.existing,
    this.initialSteps,
  });

  @override
  State<MacroBuilderScreen> createState() => _MacroBuilderScreenState();
}

class _MacroBuilderScreenState extends State<MacroBuilderScreen> {
  late final TextEditingController _name;
  late final TextEditingController _triggers;
  late List<MacroStep> _steps;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController(text: widget.existing?.name ?? '');
    _triggers = TextEditingController(
      text: widget.existing?.triggerPhrases.join(', ') ?? '',
    );
    _steps = List.of(widget.existing?.steps ?? widget.initialSteps ?? []);
  }

  @override
  void dispose() {
    _name.dispose();
    _triggers.dispose();
    super.dispose();
  }

  Future<void> _addOrEditStep([int? index]) async {
    final step = await showDialog<MacroStep>(
      context: context,
      builder: (_) =>
          _StepEditorDialog(initial: index == null ? null : _steps[index]),
    );
    if (step == null) return;
    setState(() {
      if (index == null) {
        _steps.add(step);
      } else {
        _steps[index] = step;
      }
    });
  }

  Future<void> _save() async {
    final now = DateTime.now();
    final macro = RoseMacro(
      id: widget.existing?.id ?? widget.controller.newMacroId(),
      name: _name.text.trim(),
      triggerPhrases: _triggers.text
          .split(',')
          .map((t) => t.trim())
          .where((t) => t.isNotEmpty)
          .toList(),
      steps: _steps,
      createdAt: widget.existing?.createdAt ?? now,
      updatedAt: now,
      runCount: widget.existing?.runCount ?? 0,
      lastRunAt: widget.existing?.lastRunAt,
      isSample: widget.existing?.isSample ?? false,
    );
    final errors = await widget.controller.saveRecordedMacro(macro);
    if (!mounted) return;
    if (errors.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errors.join('\n'))));
      return;
    }
    Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.existing == null ? 'Naya macro' : 'Macro edit karo'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
        children: [
          TextField(
            controller: _name,
            decoration: const InputDecoration(
              labelText: 'Macro ka naam (bolne wala)',
              hintText: 'Mera video mode',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _triggers,
            decoration: const InputDecoration(
              labelText: 'Aur trigger phrases (comma se alag)',
              hintText: 'video mode on karo, recording mode',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 18),
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Steps (order me chalenge)',
                  style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _addOrEditStep(),
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('Step jodo'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (_steps.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 20),
              child: Text(
                'Koi step nahi hai. Example: YouTube kholo → 2 second ruko '
                '→ "Subscriptions" par tap karo.',
                textAlign: TextAlign.center,
                style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12.5),
              ),
            ),
          for (var i = 0; i < _steps.length; i++)
            Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: CircleAvatar(
                  radius: 13,
                  child: Text('${i + 1}', style: const TextStyle(fontSize: 11)),
                ),
                title: Text(
                  _steps[i].describe(),
                  style: const TextStyle(fontSize: 13.5),
                ),
                subtitle: Text(switch (_steps[i].safety().tier) {
                  ActionTier.safe => _steps[i].type.label,
                  ActionTier.confirm =>
                    '${_steps[i].type.label} • confirm lagega',
                  ActionTier.blocked => '${_steps[i].type.label} • BLOCKED',
                }, style: const TextStyle(fontSize: 11)),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Upar',
                      onPressed: i == 0
                          ? null
                          : () => setState(() {
                              final s = _steps.removeAt(i);
                              _steps.insert(i - 1, s);
                            }),
                      icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                    ),
                    IconButton(
                      tooltip: 'Neeche',
                      onPressed: i == _steps.length - 1
                          ? null
                          : () => setState(() {
                              final s = _steps.removeAt(i);
                              _steps.insert(i + 1, s);
                            }),
                      icon: const Icon(Icons.arrow_downward_rounded, size: 17),
                    ),
                    IconButton(
                      tooltip: 'Delete',
                      onPressed: () => setState(() => _steps.removeAt(i)),
                      icon: const Icon(Icons.delete_outline_rounded, size: 17),
                    ),
                  ],
                ),
                onTap: () => _addOrEditStep(i),
              ),
            ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: FilledButton.icon(
            onPressed: _save,
            icon: const Icon(Icons.save_rounded, size: 18),
            label: const Text('Macro save karo'),
          ),
        ),
      ),
    );
  }
}

class _StepEditorDialog extends StatefulWidget {
  final MacroStep? initial;
  const _StepEditorDialog({this.initial});

  @override
  State<_StepEditorDialog> createState() => _StepEditorDialogState();
}

class _StepEditorDialogState extends State<_StepEditorDialog> {
  late MacroStepType _type;
  late final TextEditingController _value;
  late final TextEditingController _number;
  String _direction = 'down';
  String _mode = 'normal';
  bool _enabled = true;
  bool _submit = false;
  String _credentialField = 'password';

  @override
  void initState() {
    super.initState();
    final s = widget.initial;
    _type = s?.type ?? MacroStepType.openApp;
    _value = TextEditingController(
      text: switch (_type) {
        MacroStepType.openApp => s?.app ?? '',
        MacroStepType.tapElement => s?.query ?? '',
        MacroStepType.typeText || MacroStepType.speak => s?.text ?? '',
        MacroStepType.openSettings => s?.section ?? 'wifi',
        MacroStepType.useCredential => s?.credentialId ?? '',
        _ => '',
      },
    );
    _number = TextEditingController(
      text: switch (_type) {
        MacroStepType.wait => '${s?.seconds ?? 2}',
        MacroStepType.volume ||
        MacroStepType.brightness => '${s?.percent ?? 50}',
        _ => '',
      },
    );
    _direction = s?.direction ?? 'down';
    _mode = s?.mode ?? 'normal';
    _enabled = s?.enabled ?? true;
    _submit = s?.submit ?? false;
    _credentialField = s?.credentialField ?? 'password';
  }

  @override
  void dispose() {
    _value.dispose();
    _number.dispose();
    super.dispose();
  }

  String get _valueLabel => switch (_type) {
    MacroStepType.openApp => 'App ka naam (WhatsApp, YouTube...)',
    MacroStepType.tapElement => 'Button/element ka text ("Send", "Search"...)',
    MacroStepType.typeText => 'Likha jaane wala text',
    MacroStepType.speak => 'Rose kya bole',
    MacroStepType.openSettings => 'Settings section (wifi, bluetooth, dnd...)',
    MacroStepType.useCredential =>
        'Locker entry ID (khaali = is app ka login)',
    _ => 'Value',
  };

  bool get _needsValue => switch (_type) {
    MacroStepType.openApp ||
    MacroStepType.tapElement ||
    MacroStepType.typeText ||
    MacroStepType.speak ||
    MacroStepType.openSettings ||
    MacroStepType.useCredential => true,
    _ => false,
  };

  bool get _needsNumber => switch (_type) {
    MacroStepType.wait ||
    MacroStepType.volume ||
    MacroStepType.brightness => true,
    _ => false,
  };

  void _done() {
    final value = _value.text.trim();
    final number = double.tryParse(_number.text.trim());
    final step = MacroStep(
      type: _type,
      app: _type == MacroStepType.openApp ? value : '',
      query: _type == MacroStepType.tapElement ? value : '',
      resourceId: widget.initial?.resourceId ?? '',
      packageName: widget.initial?.packageName ?? '',
      text: (_type == MacroStepType.typeText || _type == MacroStepType.speak)
          ? value
          : '',
      submit: _submit,
      direction: _direction,
      seconds: _type == MacroStepType.wait ? (number ?? 2) : 1,
      section: _type == MacroStepType.openSettings ? value : 'general',
      enabled: _enabled,
      percent:
          (_type == MacroStepType.volume || _type == MacroStepType.brightness)
          ? (number?.round() ?? 50).clamp(0, 100)
          : null,
      mode: _mode,
      credentialId: _type == MacroStepType.useCredential ? value : '',
      credentialField: _credentialField,
      xRatio: widget.initial?.xRatio,
      yRatio: widget.initial?.yRatio,
    );
    final errors = step.validate();
    if (errors.isNotEmpty) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(errors.first)));
      return;
    }
    Navigator.pop(context, step);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Step'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<MacroStepType>(
              initialValue: _type,
              decoration: const InputDecoration(
                labelText: 'Step type',
                border: OutlineInputBorder(),
              ),
              items: MacroStepType.values
                  .map((t) => DropdownMenuItem(value: t, child: Text(t.label)))
                  .toList(),
              onChanged: (t) => setState(() => _type = t ?? _type),
            ),
            if (_needsValue) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _value,
                decoration: InputDecoration(
                  labelText: _valueLabel,
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
            if (_needsNumber) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _number,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: _type == MacroStepType.wait
                      ? 'Kitne second (1–30)'
                      : 'Percent (0–100)',
                  border: const OutlineInputBorder(),
                ),
              ),
            ],
            if (_type == MacroStepType.scroll ||
                _type == MacroStepType.swipe) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _direction,
                decoration: const InputDecoration(
                  labelText: 'Direction',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'down', child: Text('Neeche (down)')),
                  DropdownMenuItem(value: 'up', child: Text('Upar (up)')),
                  DropdownMenuItem(
                    value: 'left',
                    child: Text('Baayein (left)'),
                  ),
                  DropdownMenuItem(
                    value: 'right',
                    child: Text('Daayein (right)'),
                  ),
                ],
                onChanged: (v) => setState(() => _direction = v ?? 'down'),
              ),
            ],
            if (_type == MacroStepType.ringer) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _mode,
                decoration: const InputDecoration(
                  labelText: 'Ringer mode',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'normal', child: Text('Normal')),
                  DropdownMenuItem(value: 'vibrate', child: Text('Vibrate')),
                  DropdownMenuItem(value: 'silent', child: Text('Silent')),
                ],
                onChanged: (v) => setState(() => _mode = v ?? 'normal'),
              ),
            ],
            if (_type == MacroStepType.useCredential) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _credentialField,
                decoration: const InputDecoration(
                  labelText: 'Kaunsa field bharna hai',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 'username', child: Text('Username')),
                  DropdownMenuItem(value: 'password', child: Text('Password')),
                  DropdownMenuItem(
                    value: 'totp',
                    child: Text('Authenticator code'),
                  ),
                ],
                onChanged: (v) =>
                    setState(() => _credentialField = v ?? 'password'),
              ),
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'Password macro me save nahi hota — sirf entry ID. '
                  'Chalne par confirm card aayega.',
                  style: TextStyle(fontSize: 12),
                ),
              ),
            ],
            if (_type == MacroStepType.torch)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Torch ON'),
                value: _enabled,
                onChanged: (v) => setState(() => _enabled = v),
              ),
            if (_type == MacroStepType.typeText)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Likh kar bhej bhi do (Send)'),
                subtitle: const Text('Is par confirm card lagega'),
                value: _submit,
                onChanged: (v) => setState(() => _submit = v),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _done, child: const Text('Step jodo')),
      ],
    );
  }
}
