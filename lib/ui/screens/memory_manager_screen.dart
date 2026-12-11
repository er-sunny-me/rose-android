import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/macro_recorder.dart';
import '../../services/memory_manager.dart';
import '../../state/agent_controller.dart';

/// "Rose ki Yaadein" — Memory Manager + encrypted backup (Update 6).
///
/// Search/edit/delete/pin/expire every memory, resolve contradictions,
/// and export/import a password-encrypted backup (memories + macros,
/// never API keys). Everything stays on-device unless the user copies
/// the encrypted backup text somewhere themselves.
class MemoryManagerScreen extends StatefulWidget {
  final AgentController controller;

  const MemoryManagerScreen({super.key, required this.controller});

  @override
  State<MemoryManagerScreen> createState() => _MemoryManagerScreenState();
}

class _MemoryManagerScreenState extends State<MemoryManagerScreen> {
  List<RoseMemory> _all = const [];
  bool _loading = true;
  String _query = '';
  String? _category;
  MemorySort _sort = MemorySort.recent;
  int? _lastBackupMs;
  final TextEditingController _searchCtrl = TextEditingController();

  AgentController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _reload() async {
    final memories = await c.loadAllMemories();
    final lastBackup = await c.lastBackupMs();
    if (!mounted) return;
    setState(() {
      _all = memories;
      _lastBackupMs = lastBackup;
      _loading = false;
    });
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  String _dateLabel(int ms) {
    if (ms <= 0) return '';
    final d = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${d.day}/${d.month}/${d.year}';
  }

  String _sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Future<void> _addMemory() async {
    final ctrl = TextEditingController();
    String category = 'note';
    int expiryDays = 0;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Rose, yaad rakho…'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: ctrl,
                maxLines: 3,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'e.g. Mera office 10 baje khulta hai',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                initialValue: category,
                decoration: const InputDecoration(
                  labelText: 'Category',
                  border: OutlineInputBorder(),
                ),
                items: const ['fact', 'preference', 'person', 'note', 'routine']
                    .map((v) => DropdownMenuItem(value: v, child: Text(v)))
                    .toList(),
                onChanged: (v) => setLocal(() => category = v ?? 'note'),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                initialValue: expiryDays,
                decoration: const InputDecoration(
                  labelText: 'Expiry',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Kabhi nahi')),
                  DropdownMenuItem(value: 7, child: Text('7 din')),
                  DropdownMenuItem(value: 30, child: Text('30 din')),
                  DropdownMenuItem(value: 90, child: Text('90 din')),
                ],
                onChanged: (v) => setLocal(() => expiryDays = v ?? 0),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Yaad rakho'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || ctrl.text.trim().isEmpty) return;
    if (expiryDays > 0) {
      // Save with expiry through the bridge via a temporary edit path:
      // addMemoryNote has no expiry, so save then set expiry by edit.
      await c.addMemoryNote(ctrl.text.trim(), category: category);
      final all = await c.loadAllMemories();
      final newest = all.isEmpty ? null : all.first;
      if (newest != null && newest.content == ctrl.text.trim()) {
        await c.editMemory(
          newest.copyWith(
            expiresAtMs: DateTime.now()
                .add(Duration(days: expiryDays))
                .millisecondsSinceEpoch,
          ),
        );
      }
    } else {
      await c.addMemoryNote(ctrl.text.trim(), category: category);
    }
    _snack('Yaad kar liya.');
    await _reload();
  }

  Future<void> _editMemory(RoseMemory memory) async {
    final ctrl = TextEditingController(text: memory.content);
    String category = memory.category;
    int expiryDays = memory.expiresAtMs == null
        ? 0
        : ((memory.expiresAtMs! - DateTime.now().millisecondsSinceEpoch) /
                  (24 * 60 * 60 * 1000))
              .ceil()
              .clamp(1, 365);
    bool pinned = memory.pinned;
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Yaad badlo'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: ctrl,
                  maxLines: 4,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<String>(
                  initialValue:
                      const [
                        'fact',
                        'preference',
                        'person',
                        'note',
                        'routine',
                        'task',
                      ].contains(category)
                      ? category
                      : 'fact',
                  decoration: const InputDecoration(
                    labelText: 'Category',
                    border: OutlineInputBorder(),
                  ),
                  items:
                      const [
                            'fact',
                            'preference',
                            'person',
                            'note',
                            'routine',
                            'task',
                          ]
                          .map(
                            (v) => DropdownMenuItem(value: v, child: Text(v)),
                          )
                          .toList(),
                  onChanged: (v) => setLocal(() => category = v ?? 'fact'),
                ),
                const SizedBox(height: 10),
                DropdownButtonFormField<int>(
                  initialValue: const [0, 7, 30, 90].contains(expiryDays)
                      ? expiryDays
                      : 0,
                  decoration: const InputDecoration(
                    labelText: 'Expiry (aaj se)',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('Kabhi nahi')),
                    DropdownMenuItem(value: 7, child: Text('7 din')),
                    DropdownMenuItem(value: 30, child: Text('30 din')),
                    DropdownMenuItem(value: 90, child: Text('90 din')),
                  ],
                  onChanged: (v) => setLocal(() => expiryDays = v ?? 0),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Pin karo (hamesha upar)'),
                  value: pinned,
                  onChanged: (v) => setLocal(() => pinned = v),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved != true || ctrl.text.trim().isEmpty) return;
    final ok = await c.editMemory(
      memory.copyWith(
        content: ctrl.text.trim(),
        category: category,
        pinned: pinned,
        clearExpiry: expiryDays == 0,
        expiresAtMs: expiryDays == 0
            ? null
            : DateTime.now()
                  .add(Duration(days: expiryDays))
                  .millisecondsSinceEpoch,
      ),
    );
    _snack(ok ? 'Yaad update ho gayi.' : 'Update nahi hua, dobara try karo.');
    await _reload();
  }

  Future<void> _deleteMemory(RoseMemory memory) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131A2B),
        title: const Text('Ye yaad bhool jaun?'),
        content: Text(memory.content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nahi'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Haan, bhool jao'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await c.deleteMemoryItem(memory.id);
    _snack('Bhool gayi.');
    await _reload();
  }

  Future<void> _deleteExpired() async {
    final count = await c.deleteExpiredMemoriesNow();
    _snack(
      count == 0
          ? 'Koi expired yaad nahi hai.'
          : '$count expired yaadein delete ho gayin.',
    );
    await _reload();
  }

  Future<void> _deleteAll() async {
    final ctrl = TextEditingController();
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Saari yaadein delete?'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Rose ${_all.length} yaadein bhool jayegi. Ye wapas nahi '
                'aayega. Confirm karne ke liye DELETE likho.',
              ),
              const SizedBox(height: 10),
              TextField(
                controller: ctrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'DELETE',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) => setLocal(() {}),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: ctrl.text.trim() == 'DELETE'
                  ? () => Navigator.pop(ctx, true)
                  : null,
              child: const Text('Sab delete karo'),
            ),
          ],
        ),
      ),
    );
    if (yes != true) return;
    final count = await c.deleteAllMemoriesNow();
    _snack('$count yaadein delete ho gayin. Rose ab fresh hai.');
    await _reload();
  }

  Future<void> _exportBackup() async {
    final pwCtrl = TextEditingController();
    final pw2Ctrl = TextEditingController();
    bool includeSensitive = false;
    final sensitiveCount = _all.where((m) => m.isSensitive).length;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Encrypted backup banao'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Backup me ${_all.length} yaadein + '
                  '${c.recordedMacros.length} macros jayenge. '
                  'API keys/tokens kabhi nahi jate. Password yaad rakhna — '
                  'bina password backup khulega nahi, aur password kahin '
                  'save nahi hota.',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: pwCtrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Backup password',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: pw2Ctrl,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Password dobara likho',
                    border: OutlineInputBorder(),
                  ),
                ),
                if (sensitiveCount > 0)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      'Sensitive yaadein bhi shamil karo ($sensitiveCount)',
                      style: const TextStyle(fontSize: 13),
                    ),
                    subtitle: const Text(
                      'OTP/password jaisi yaadein default me bahar rehti hain.',
                      style: TextStyle(fontSize: 11.5),
                    ),
                    value: includeSensitive,
                    onChanged: (v) => setLocal(() => includeSensitive = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Backup banao'),
            ),
          ],
        ),
      ),
    );
    if (go != true) return;
    if (pwCtrl.text.length < 6) {
      _snack('Password kam se kam 6 character ka rakho.');
      return;
    }
    if (pwCtrl.text != pw2Ctrl.text) {
      _snack('Dono password match nahi hue.');
      return;
    }
    try {
      final result = await c.exportEncryptedBackup(
        password: pwCtrl.text,
        includeSensitive: includeSensitive,
      );
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Backup ready hai 🔐'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${result.memories} yaadein + ${result.macros} macros '
                  'encrypt ho gaye'
                  '${result.excludedSensitive > 0 ? ' (${result.excludedSensitive} sensitive bahar rakhi)' : ''}. '
                  'Neeche wala text copy karke kahin safe jagah save kar lo '
                  '(Notes/Drive/email khud ko).',
                  style: const TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B0F19),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: SelectableText(
                    result.envelope,
                    style: const TextStyle(
                      fontSize: 10,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Band karo'),
            ),
            FilledButton.icon(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: result.envelope));
                if (ctx.mounted) Navigator.pop(ctx);
                _snack('Backup copy ho gaya. Safe jagah paste kar do.');
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('Copy karo'),
            ),
          ],
        ),
      );
      await _reload();
    } on RoseBackupException catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _importBackup() async {
    final textCtrl = TextEditingController();
    final pwCtrl = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131A2B),
        title: const Text('Backup se wapas lao'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: textCtrl,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Encrypted backup text paste karo',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: pwCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Backup password',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Check karo'),
          ),
        ],
      ),
    );
    if (go != true) return;
    final ({
      List<RoseMemory> memories,
      List<RoseMacro> macros,
      int exportedAtMs,
    })
    preview;
    try {
      preview = c.previewEncryptedBackup(textCtrl.text, pwCtrl.text);
    } on RoseBackupException catch (e) {
      _snack(e.message);
      return;
    }
    final plan = MemoryManagerLogic.planMerge(
      existing: _all,
      incoming: preview.memories,
    );
    if (!mounted) return;
    bool replace = false;
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('Backup mil gaya'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${preview.memories.length} yaadein + '
                '${preview.macros.length} macros hain is backup me'
                '${preview.exportedAtMs > 0 ? ' (${_dateLabel(preview.exportedAtMs)} ka backup)' : ''}.',
              ),
              const SizedBox(height: 8),
              Text(
                'Merge: ${plan.toAdd.length} nayi yaadein judengi, '
                '${plan.duplicates} duplicate skip hongi'
                '${plan.conflictCount > 0 ? ', ${plan.conflictCount} conflict Conflicts section me dikhega' : ''}.',
                style: const TextStyle(fontSize: 13),
              ),
              RadioGroup<bool>(
                groupValue: replace,
                onChanged: (v) => setLocal(() => replace = v ?? false),
                child: const Column(
                  children: [
                    RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Merge karo (purani yaadein bhi rahen)'),
                      value: false,
                    ),
                    RadioListTile<bool>(
                      contentPadding: EdgeInsets.zero,
                      title: Text('Replace karo (purani sab delete)'),
                      value: true,
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Import karo'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;
    final result = await c.importBackup(
      incomingMemories: preview.memories,
      incomingMacros: preview.macros,
      replace: replace,
    );
    _snack(
      '${result.memoriesAdded} yaadein + ${result.macrosAdded} macros '
      'aa gaye${result.duplicates > 0 ? ' (${result.duplicates} duplicate skip)' : ''}.',
    );
    await _reload();
  }

  Widget _badge(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final stats = MemoryManagerLogic.stats(_all, nowMs);
    final conflicts = MemoryManagerLogic.findConflicts(_all, nowMs: nowMs);
    final categories = <String>{for (final m in _all) m.category}.toList()
      ..sort();
    final visible = MemoryManagerLogic.filterAndSort(
      _all,
      query: _query,
      category: _category,
      sort: _sort,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Rose ki Yaadein'),
        actions: [
          PopupMenuButton<String>(
            onSelected: (v) {
              switch (v) {
                case 'expired':
                  _deleteExpired();
                case 'all':
                  _deleteAll();
                case 'export':
                  _exportBackup();
                case 'import':
                  _importBackup();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'export',
                child: Text('Encrypted backup banao'),
              ),
              PopupMenuItem(
                value: 'import',
                child: Text('Backup se wapas lao'),
              ),
              PopupMenuItem(
                value: 'expired',
                child: Text('Expired yaadein delete karo'),
              ),
              PopupMenuItem(
                value: 'all',
                child: Text('Saari yaadein delete karo'),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addMemory,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Yaad rakho'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                Text(
                  'Rose ko yaad hai — aur control aapke haath me hai. '
                  'Yaadein phone par hi rehti hain; backup bhi encrypted.',
                  style: TextStyle(fontSize: 12.5, color: Colors.grey.shade400),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _badge('${stats.total} yaadein', const Color(0xFF38BDF8)),
                    _badge(
                      '~${_sizeLabel(stats.approxBytes)}',
                      const Color(0xFF94A3B8),
                    ),
                    if (stats.pinned > 0)
                      _badge('${stats.pinned} pinned', const Color(0xFFFBBF24)),
                    if (stats.expired > 0)
                      _badge(
                        '${stats.expired} expired',
                        const Color(0xFFF87171),
                      ),
                    if (stats.sensitive > 0)
                      _badge(
                        '${stats.sensitive} sensitive',
                        const Color(0xFFFB923C),
                      ),
                    if (stats.oldestMs != null)
                      _badge(
                        'sabse purani ${_dateLabel(stats.oldestMs!)}',
                        const Color(0xFF94A3B8),
                      ),
                    _badge(
                      _lastBackupMs == null
                          ? 'backup kabhi nahi liya'
                          : 'last backup ${_dateLabel(_lastBackupMs!)}',
                      _lastBackupMs == null
                          ? const Color(0xFFFB923C)
                          : const Color(0xFF34D399),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.tonalIcon(
                        onPressed: _exportBackup,
                        icon: const Icon(Icons.lock_rounded, size: 17),
                        label: const Text('Encrypted backup'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _importBackup,
                        icon: const Icon(Icons.restore_rounded, size: 17),
                        label: const Text('Backup lao'),
                      ),
                    ),
                  ],
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Expired yaadein app khulte hi delete karo',
                    style: TextStyle(fontSize: 13.5),
                  ),
                  subtitle: const Text(
                    'Band rakho to expired yaadein sirf recall se bahar '
                    'rehti hain, yahan dikhti rehti hain.',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: c.settings.memoryAutoDeleteExpired,
                  onChanged: (v) async {
                    await c.updateSettings(
                      c.settings.copyWith(memoryAutoDeleteExpired: v),
                    );
                    setState(() {});
                  },
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Morning Brief me backup reminder',
                    style: TextStyle(fontSize: 13.5),
                  ),
                  subtitle: const Text(
                    'Backup 30 din se purana ho to subah yaad dilayegi.',
                    style: TextStyle(fontSize: 11.5),
                  ),
                  value: c.settings.memoryBackupReminder,
                  onChanged: (v) async {
                    await c.updateSettings(
                      c.settings.copyWith(memoryBackupReminder: v),
                    );
                    setState(() {});
                  },
                ),
                if (conflicts.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    'Conflicts — kaunsi baat sahi hai?',
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                      color: Colors.orange.shade300,
                    ),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Ek hi baat ke do alag jawab yaad hain. Jo sahi hai '
                    'use rakho, baaki ko bhool jao — Rose khud kuch '
                    'delete nahi karegi.',
                    style: TextStyle(fontSize: 12),
                  ),
                  for (final conflict in conflicts)
                    Card(
                      color: const Color(0xFF1C1608),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              conflict.subject,
                              style: const TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 13,
                              ),
                            ),
                            for (final m in conflict.memories)
                              ListTile(
                                contentPadding: EdgeInsets.zero,
                                dense: true,
                                title: Text(
                                  m.content,
                                  style: const TextStyle(fontSize: 13),
                                ),
                                subtitle: Text(
                                  _dateLabel(m.updatedAtMs),
                                  style: const TextStyle(fontSize: 11),
                                ),
                                trailing: TextButton(
                                  onPressed: () => _deleteMemory(m),
                                  child: const Text('Bhool jao'),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 14),
                TextField(
                  controller: _searchCtrl,
                  decoration: const InputDecoration(
                    hintText: 'Yaadein khojo…',
                    prefixIcon: Icon(Icons.search_rounded),
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _query = v),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: const Text('Sab'),
                              selected: _category == null,
                              onSelected: (_) =>
                                  setState(() => _category = null),
                            ),
                            for (final cat in categories) ...[
                              const SizedBox(width: 6),
                              ChoiceChip(
                                label: Text(cat),
                                selected: _category == cat,
                                onSelected: (_) =>
                                    setState(() => _category = cat),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                    PopupMenuButton<MemorySort>(
                      icon: const Icon(Icons.sort_rounded),
                      initialValue: _sort,
                      onSelected: (v) => setState(() => _sort = v),
                      itemBuilder: (_) => const [
                        PopupMenuItem(
                          value: MemorySort.recent,
                          child: Text('Nayi pehle'),
                        ),
                        PopupMenuItem(
                          value: MemorySort.oldest,
                          child: Text('Purani pehle'),
                        ),
                        PopupMenuItem(
                          value: MemorySort.importance,
                          child: Text('Important pehle'),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                if (visible.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: Text(
                        _all.isEmpty
                            ? 'Abhi koi yaad nahi hai.\n"Yaad rakho" dabakar pehli baat sikhao, '
                                  'ya bolo: "Rose, yaad rakho mera office 10 baje khulta hai".'
                            : 'Is search se kuch nahi mila.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Colors.grey.shade400),
                      ),
                    ),
                  )
                else
                  for (final m in visible)
                    Card(
                      color: const Color(0xFF131A2B),
                      child: ListTile(
                        leading: Icon(
                          m.pinned
                              ? Icons.push_pin_rounded
                              : Icons.psychology_rounded,
                          color: m.pinned
                              ? const Color(0xFFFBBF24)
                              : const Color(0xFF38BDF8),
                        ),
                        title: Text(
                          m.content,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: m.isExpiredAt(nowMs)
                                ? Colors.grey.shade500
                                : null,
                            decoration: m.isExpiredAt(nowMs)
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 5),
                          child: Wrap(
                            spacing: 5,
                            runSpacing: 4,
                            children: [
                              _badge(m.category, const Color(0xFF38BDF8)),
                              if (m.createdAtMs > 0)
                                _badge(
                                  _dateLabel(m.createdAtMs),
                                  const Color(0xFF94A3B8),
                                ),
                              if (m.source.isNotEmpty)
                                _badge(m.source, const Color(0xFFA78BFA)),
                              if (m.expiresAtMs != null)
                                _badge(
                                  m.isExpiredAt(nowMs)
                                      ? 'expired'
                                      : 'expiry ${_dateLabel(m.expiresAtMs!)}',
                                  const Color(0xFFF87171),
                                ),
                              if (m.isSensitive)
                                _badge('sensitive', const Color(0xFFFB923C)),
                            ],
                          ),
                        ),
                        trailing: PopupMenuButton<String>(
                          onSelected: (v) async {
                            switch (v) {
                              case 'edit':
                                await _editMemory(m);
                              case 'pin':
                                await c.setMemoryPinned(m, !m.pinned);
                                await _reload();
                              case 'delete':
                                await _deleteMemory(m);
                            }
                          },
                          itemBuilder: (_) => [
                            const PopupMenuItem(
                              value: 'edit',
                              child: Text('Badlo'),
                            ),
                            PopupMenuItem(
                              value: 'pin',
                              child: Text(m.pinned ? 'Unpin karo' : 'Pin karo'),
                            ),
                            const PopupMenuItem(
                              value: 'delete',
                              child: Text('Bhool jao'),
                            ),
                          ],
                        ),
                        onTap: () => _editMemory(m),
                      ),
                    ),
              ],
            ),
    );
  }
}
