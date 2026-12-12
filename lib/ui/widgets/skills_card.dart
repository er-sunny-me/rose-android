import 'package:material_ui/material_ui.dart';

import '../../services/skills.dart';

const _cardBg = Color(0xFF131A2B);
const _cardBorder = Color(0xFF283548);
const _muted = Color(0xFF94A3B8);
const _accent = Color(0xFF34D399);
const _fieldBg = Color(0xFF0B0F19);

/// Settings → Skills: saari skills (bundled + user ki banayi hui),
/// ON/OFF switch, tap karke edit, nayi skill banao. Bundled skill
/// edit karne se user version banta hai — original Reset se wapas.
class SkillsCard extends StatefulWidget {
  const SkillsCard({super.key});

  @override
  State<SkillsCard> createState() => _SkillsCardState();
}

class _SkillsCardState extends State<SkillsCard> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    SkillsRegistry.instance.ensureLoaded().then((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  Future<void> _openEditor([Skill? skill]) async {
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => SkillEditorScreen(skill: skill)),
    );
    if (changed == true && mounted) setState(() {});
  }

  String _badge(Skill s) {
    if (s.isEdited) return 'Edited';
    if (s.isUserCreated) return 'Meri skill';
    return 'Bundled';
  }

  @override
  Widget build(BuildContext context) {
    final registry = SkillsRegistry.instance;
    return Material(
      color: _cardBg,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: _cardBorder),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.bolt, size: 20, color: Color(0xFFFBBF24)),
                SizedBox(width: 8),
                Text(
                  'Skills',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Skill ON ho to uske rules Rose ki instructions me jud jate '
              'hain. Kisi skill par tap karke apni pasand se edit karo, '
              'ya nayi skill banao.',
              style: TextStyle(fontSize: 12, color: _muted),
            ),
            const SizedBox(height: 10),
            if (!_ready)
              const Text(
                'Skills load ho rahi hain...',
                style: TextStyle(fontSize: 12, color: _muted),
              )
            else if (registry.skills.isEmpty)
              const Text(
                'Abhi koi skill nahi hai — neeche se pehli banao.',
                style: TextStyle(fontSize: 12, color: _muted),
              )
            else
              for (final skill in registry.skills)
                InkWell(
                  onTap: () => _openEditor(skill),
                  borderRadius: BorderRadius.circular(10),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          registry.isActive(skill)
                              ? Icons.bolt
                              : Icons.bolt_outlined,
                          size: 18,
                          color: registry.isActive(skill) ? _accent : _muted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text.rich(
                                TextSpan(
                                  text: skill.name,
                                  style: const TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  children: [
                                    TextSpan(
                                      text:
                                          '  ·  ${_badge(skill)}'
                                          '${registry.isActive(skill) ? '  ·  ACTIVE' : ''}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w400,
                                        color: _muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (skill.description.isNotEmpty)
                                Text(
                                  skill.description,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: _muted,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const Icon(
                          Icons.edit_outlined,
                          size: 16,
                          color: _muted,
                        ),
                        Switch(
                          value: registry.isActive(skill),
                          onChanged: (v) async {
                            if (v) {
                              await registry.activate(skill.id);
                            } else {
                              await registry.deactivate(skill.id);
                            }
                            if (mounted) setState(() {});
                          },
                        ),
                      ],
                    ),
                  ),
                ),
            const SizedBox(height: 10),
            FilledButton.tonalIcon(
              onPressed: _ready ? () => _openEditor() : null,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Nayi skill'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Skill editor: naam, description (kab use ho), instructions.
/// Bundled skill par Save = user version (original safe, Reset se
/// wapas); user skill par Delete bhi hai.
class SkillEditorScreen extends StatefulWidget {
  final Skill? skill;
  const SkillEditorScreen({super.key, this.skill});

  @override
  State<SkillEditorScreen> createState() => _SkillEditorScreenState();
}

class _SkillEditorScreenState extends State<SkillEditorScreen> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _descCtrl;
  late final TextEditingController _bodyCtrl;
  bool _busy = false;
  String? _error;

  bool get _isNew => widget.skill == null;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.skill?.name ?? '');
    _descCtrl = TextEditingController(text: widget.skill?.description ?? '');
    _bodyCtrl = TextEditingController(text: widget.skill?.body ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _bodyCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await SkillsRegistry.instance.saveUserSkill(
        id: widget.skill?.id,
        name: _nameCtrl.text,
        description: _descCtrl.text,
        body: _bodyCtrl.text,
      );
      if (mounted) Navigator.of(context).pop(true);
    } on ArgumentError catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = e.message.toString();
        });
      }
    }
  }

  Future<void> _confirmAndRun({
    required String title,
    required String message,
    required String actionLabel,
    required Future<void> Function() run,
  }) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: _cardBg,
        title: Text(title, style: const TextStyle(fontSize: 16)),
        content: Text(message, style: const TextStyle(fontSize: 13)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Nahi'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    await run();
    if (mounted) Navigator.of(context).pop(true);
  }

  InputDecoration _decoration(String label, String hint) => InputDecoration(
    labelText: label,
    hintText: hint,
    filled: true,
    fillColor: _fieldBg,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
  );

  @override
  Widget build(BuildContext context) {
    final skill = widget.skill;
    return Scaffold(
      backgroundColor: _fieldBg,
      appBar: AppBar(
        backgroundColor: _fieldBg,
        title: Text(_isNew ? 'Nayi skill' : 'Skill edit karo'),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                decoration: _decoration('Naam', 'Jaise: research, study-help'),
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _descCtrl,
                decoration: _decoration(
                  'Description — kab use ho',
                  'Jaise: Kisi topic par gehri research ke liye',
                ),
                maxLines: 2,
                textInputAction: TextInputAction.next,
              ),
              const SizedBox(height: 12),
              Expanded(
                child: TextField(
                  controller: _bodyCtrl,
                  decoration: _decoration(
                    'Instructions',
                    'Rose ko is skill me kya-kya karna hai, '
                        'step by step likho...',
                  ),
                  maxLines: null,
                  expands: true,
                  textAlignVertical: TextAlignVertical.top,
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: 10),
                Text(
                  _error!,
                  style: const TextStyle(
                    fontSize: 12.5,
                    color: Color(0xFFF87171),
                  ),
                ),
              ],
              const SizedBox(height: 10),
              const Text(
                'Save karte hi text chat me naya version chalega. Voice '
                'session chal raha ho to badlav agle session se lagega.',
                style: TextStyle(fontSize: 11.5, color: _muted),
              ),
              if (skill != null && skill.isBundled) ...[
                const SizedBox(height: 4),
                Text(
                  skill.isEdited
                      ? 'Ye tumhara edited version hai. Reset karne se '
                            'original bundled skill wapas aa jayegi.'
                      : 'Ye bundled skill hai — edit karne se tumhara '
                            'version banega, original hamesha safe rahega.',
                  style: const TextStyle(fontSize: 11.5, color: _muted),
                ),
              ],
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _busy ? null : _save,
                      child: const Text('Save karo'),
                    ),
                  ),
                  if (skill != null && skill.isEdited) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _confirmAndRun(
                              title: 'Original wapas lao?',
                              message:
                                  'Tumhara edited version hat jayega aur '
                                  'bundled original skill chalegi.',
                              actionLabel: 'Reset karo',
                              run: () =>
                                  SkillsRegistry.instance.resetSkill(skill.id),
                            ),
                      child: const Text('Reset'),
                    ),
                  ],
                  if (skill != null && skill.isUserCreated) ...[
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: _busy
                          ? null
                          : () => _confirmAndRun(
                              title: 'Skill delete karo?',
                              message:
                                  '"${skill.name}" hamesha ke liye hat '
                                  'jayegi.',
                              actionLabel: 'Delete karo',
                              run: () => SkillsRegistry.instance
                                  .deleteUserSkill(skill.id),
                            ),
                      child: const Text('Delete'),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
