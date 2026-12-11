import 'package:material_ui/material_ui.dart';

import '../../state/agent_controller.dart';

class MemoryScreen extends StatefulWidget {
  final AgentController controller;

  const MemoryScreen({super.key, required this.controller});

  @override
  State<MemoryScreen> createState() => _MemoryScreenState();
}

class _MemoryScreenState extends State<MemoryScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  int _subTab = 0; // 0 = Vector Memory, 1 = Reminders & Cron

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _showAddMemoryDialog() async {
    final contentCtrl = TextEditingController();
    String category = 'fact';
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131A2B),
        title: const Text('Save to Vector Memory'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: contentCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'e.g. My office opens at 10 AM...',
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
              items: const [
                'fact',
                'preference',
                'person',
                'note',
                'routine',
              ].map((c) => DropdownMenuItem(value: c, child: Text(c))).toList(),
              onChanged: (v) => category = v ?? 'fact',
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
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true && contentCtrl.text.trim().isNotEmpty) {
      await widget.controller.addMemoryNote(
        contentCtrl.text.trim(),
        category: category,
      );
    }
  }

  Future<void> _showAddReminderDialog() async {
    final titleCtrl = TextEditingController();
    final instrCtrl = TextEditingController();
    final valCtrl = TextEditingController(text: '10m');
    String scheduleType = 'once';
    bool autoExec = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('New Reminder / Cron Job'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    hintText: 'e.g. Water Reminder',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: instrCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Message / Agent Task',
                    hintText: "e.g. It's time to drink water",
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: scheduleType,
                  decoration: const InputDecoration(
                    labelText: 'Schedule Type',
                    border: OutlineInputBorder(),
                  ),
                  items: const ['once', 'daily', 'interval', 'cron']
                      .map((t) => DropdownMenuItem(value: t, child: Text(t)))
                      .toList(),
                  onChanged: (v) {
                    setLocal(() {
                      scheduleType = v ?? 'once';
                      if (scheduleType == 'daily') valCtrl.text = '08:30';
                      if (scheduleType == 'interval') valCtrl.text = '60m';
                      if (scheduleType == 'cron') valCtrl.text = '0 9 * * 1-5';
                      if (scheduleType == 'once') valCtrl.text = '10m';
                    });
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: valCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Value (10m, 08:30, 0 9 * * *)',
                    border: OutlineInputBorder(),
                  ),
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Auto-Execute Agent Task',
                    style: TextStyle(fontSize: 13),
                  ),
                  value: autoExec,
                  onChanged: (v) => setLocal(() => autoExec = v ?? false),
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
              child: const Text('Schedule'),
            ),
          ],
        ),
      ),
    );

    if (created == true && titleCtrl.text.trim().isNotEmpty) {
      final res = await widget.controller.createReminder(
        title: titleCtrl.text.trim(),
        instruction: instrCtrl.text.trim().isEmpty
            ? titleCtrl.text.trim()
            : instrCtrl.text.trim(),
        scheduleType: scheduleType,
        scheduleValue: valCtrl.text.trim(),
        autoExecute: autoExec,
      );
      if (mounted && res['ok'] != true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(res['error']?.toString() ?? 'Schedule failed'),
          ),
        );
      }
    }
  }

  Future<void> _showAddRoutineDialog() async {
    final titleCtrl = TextEditingController();
    final paramCtrl = TextEditingController(text: '20');
    final instrCtrl = TextEditingController();
    String triggerType = 'battery_low';

    final created = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          backgroundColor: const Color(0xFF131A2B),
          title: const Text('New Smart Event Routine'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Title',
                    hintText: 'e.g. Low Battery Saver',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButtonFormField<String>(
                  initialValue: triggerType,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Event Trigger',
                    border: OutlineInputBorder(),
                  ),
                  items: const [
                    DropdownMenuItem(
                      value: 'battery_low',
                      child: Text('Battery Below %'),
                    ),
                    DropdownMenuItem(
                      value: 'charging_connected',
                      child: Text('Charger Connected'),
                    ),
                    DropdownMenuItem(
                      value: 'wifi_disconnected',
                      child: Text('Wi-Fi Disconnected'),
                    ),
                    DropdownMenuItem(
                      value: 'wifi_connected',
                      child: Text('Wi-Fi Connected'),
                    ),
                    DropdownMenuItem(
                      value: 'bluetooth_connected',
                      child: Text('Bluetooth Device Connected'),
                    ),
                    DropdownMenuItem(
                      value: 'app_usage_limit',
                      child: Text('Daily App Usage Limit (app:mins)'),
                    ),
                  ],
                  onChanged: (v) {
                    setLocal(() {
                      triggerType = v ?? 'battery_low';
                      if (triggerType == 'battery_low') paramCtrl.text = '20';
                      if (triggerType == 'app_usage_limit') {
                        paramCtrl.text = 'instagram:30';
                      }
                      if (triggerType == 'bluetooth_connected') {
                        paramCtrl.text = '';
                      }
                      if (triggerType == 'wifi_disconnected' ||
                          triggerType == 'wifi_connected' ||
                          triggerType == 'charging_connected') {
                        paramCtrl.text = '';
                      }
                    });
                  },
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: paramCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Condition Param (optional / 20 / instagram:30)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: instrCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Action Instruction for Rose',
                    hintText: 'e.g. Turn on dark mode and lower the brightness',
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
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );

    if (created == true && instrCtrl.text.trim().isNotEmpty) {
      await widget.controller.createSmartRoutine(
        title: titleCtrl.text.trim().isEmpty
            ? triggerType
            : titleCtrl.text.trim(),
        triggerType: triggerType,
        triggerParam: paramCtrl.text.trim(),
        instruction: instrCtrl.text.trim(),
      );
    }
  }

  Future<void> _showAddMacroDialog() async {
    final titleCtrl = TextEditingController();
    final instrCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131A2B),
        title: const Text('New 1-Tap Macro'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(
                labelText: 'Macro Name',
                hintText: 'e.g. Office Mode',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: instrCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Instruction / Steps',
                hintText: 'Turn on Wi-Fi, set ringer to vibrate, keep brightness at 60%',
                border: OutlineInputBorder(),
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
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved == true &&
        titleCtrl.text.trim().isNotEmpty &&
        instrCtrl.text.trim().isNotEmpty) {
      await widget.controller.createMacro(
        title: titleCtrl.text.trim(),
        instruction: instrCtrl.text.trim(),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;

    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(
              children: [
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Memory & Cron Engine',
                        style: TextStyle(
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'SQLite vector memory, reminders & automated tasks',
                        style: TextStyle(
                          fontSize: 12,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: () =>
                      c.refreshMemoryData(searchQuery: _searchCtrl.text),
                  icon: const Icon(Icons.refresh_rounded),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: SegmentedButton<int>(
              segments: [
                ButtonSegment(
                  value: 0,
                  icon: const Icon(Icons.psychology_rounded, size: 15),
                  label: Text(
                    'Memory (${c.memories.length})',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                ButtonSegment(
                  value: 1,
                  icon: const Icon(Icons.alarm_rounded, size: 15),
                  label: Text(
                    'Cron (${c.cronJobs.length})',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
                ButtonSegment(
                  value: 2,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                  label: Text(
                    'Routines (${c.routines.length})',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
              selected: {_subTab},
              onSelectionChanged: (sel) => setState(() => _subTab = sel.first),
            ),
          ),
          if (_subTab == 0) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _searchCtrl,
                      onSubmitted: (q) => c.refreshMemoryData(searchQuery: q),
                      decoration: InputDecoration(
                        hintText: 'Vector search memories...',
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xFF131A2B),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        suffixIcon: IconButton(
                          icon: const Icon(Icons.search_rounded),
                          onPressed: () => c.refreshMemoryData(
                            searchQuery: _searchCtrl.text,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    onPressed: _showAddMemoryDialog,
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: c.memories.isEmpty
                  ? const Center(
                      child: Text(
                        'No saved memories yet.\nSay: "Remember this..." or tap + Add.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF64748B)),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: c.memories.length,
                      itemBuilder: (ctx, idx) {
                        final m = c.memories[idx];
                        final id = (m['id'] as num?)?.toInt() ?? 0;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF131A2B),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: const Color(0xFF283548)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '#${m['id']} • ${m['category']}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF38BDF8),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      m['content']?.toString() ?? '',
                                      style: const TextStyle(fontSize: 13.5),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                onPressed: () => c.deleteMemoryItem(id),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ] else if (_subTab == 1) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed: _showAddReminderDialog,
                  icon: const Icon(Icons.add_alarm_rounded),
                  label: const Text('Add Reminder / Cron Job'),
                ),
              ),
            ),
            Expanded(
              child: c.cronJobs.isEmpty
                  ? const Center(
                      child: Text(
                        'No reminders or cron jobs yet.\nSay: "Remind me to drink water in 10 minutes"',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF64748B)),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: c.cronJobs.length,
                      itemBuilder: (ctx, idx) {
                        final j = c.cronJobs[idx];
                        final id = (j['id'] as num?)?.toInt() ?? 0;
                        final enabled = j['enabled'] == true;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF131A2B),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: enabled
                                  ? const Color(0xFFF59E0B)
                                        .withValues(alpha: 0.45)
                                  : const Color(0xFF283548),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      j['title']?.toString() ?? 'Reminder',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      j['instruction']?.toString() ?? '',
                                      style: const TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFFCBD5E1),
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${j['scheduleType']}: ${j['scheduleValue']} • Next: ${j['nextRunFormatted']}',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: Color(0xFF94A3B8),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: enabled,
                                onChanged: (val) => c.toggleReminder(id, val),
                              ),
                              IconButton(
                                onPressed: () => c.deleteReminder(id),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ] else ...[
            // 1-Tap Macros + Daily Digest + Smart Routines + Today's Screen Time
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
              child: Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: c.runDailyDigest,
                      icon: const Icon(Icons.summarize_rounded, size: 17),
                      label: const Text('Daily Digest'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: _showAddMacroDialog,
                    icon: const Icon(Icons.bolt_rounded, size: 17),
                    label: const Text('+ Macro'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: _showAddRoutineDialog,
                    icon: const Icon(Icons.add_rounded, size: 17),
                    label: const Text('Routine'),
                  ),
                ],
              ),
            ),
            if (c.macros.isNotEmpty)
              SizedBox(
                height: 42,
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: c.macros.length,
                  itemBuilder: (ctx, idx) {
                    final m = c.macros[idx];
                    final id = (m['id'] as num?)?.toInt() ?? 0;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: InputChip(
                        avatar: const Icon(
                          Icons.bolt_rounded,
                          size: 16,
                          color: Color(0xFFFBBF24),
                        ),
                        label: Text(
                          m['title']?.toString() ?? 'Macro',
                          style: const TextStyle(fontSize: 12),
                        ),
                        onPressed: () => c.runMacro(m),
                        onDeleted: () => c.deleteMacro(id),
                      ),
                    );
                  },
                ),
              ),
            if (c.appUsage.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                child: Text(
                  'Today Screen Time: ${c.appUsage.take(3).map((a) => "${a['appName']} (${a['minutesToday']}m)").join(' • ')}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: Color(0xFF38BDF8),
                  ),
                ),
              ),
            Expanded(
              child: c.routines.isEmpty
                  ? const Center(
                      child: Text(
                        'No event routines yet.\nTap "Routine" to create a Battery/Wi-Fi/Bluetooth/App-limit trigger!',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: Color(0xFF64748B)),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      itemCount: c.routines.length,
                      itemBuilder: (ctx, idx) {
                        final r = c.routines[idx];
                        final id = (r['id'] as num?)?.toInt() ?? 0;
                        final enabled = r['enabled'] == true;
                        final param = r['triggerParam']?.toString() ?? '';
                        return Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF131A2B),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: enabled
                                  ? const Color(0xFF38BDF8)
                                        .withValues(alpha: 0.45)
                                  : const Color(0xFF283548),
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      r['title']?.toString() ?? 'Routine',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w600,
                                        fontSize: 14,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Trigger: ${r['triggerType']}${param.isNotEmpty ? " ($param)" : ""}',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Color(0xFF38BDF8),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      r['instruction']?.toString() ?? '',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFFCBD5E1),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              Switch(
                                value: enabled,
                                onChanged: (val) =>
                                    c.toggleSmartRoutine(id, val),
                              ),
                              IconButton(
                                onPressed: () => c.deleteSmartRoutine(id),
                                icon: const Icon(
                                  Icons.delete_outline_rounded,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ],
      ),
    );
  }
}
