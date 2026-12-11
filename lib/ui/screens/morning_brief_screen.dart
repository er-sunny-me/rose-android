import 'package:material_ui/material_ui.dart';

import '../../services/morning_brief.dart';
import '../../state/agent_controller.dart';

/// Morning Brief (Update 2): overnight notifications triaged into
/// Important / Creator alerts / Reminders / Baaki sab, with a Hinglish
/// spoken script. Demo mode uses clearly-labelled sample data so the
/// feature can be recorded for video on a quiet phone.
class MorningBriefScreen extends StatefulWidget {
  final AgentController controller;

  const MorningBriefScreen({super.key, required this.controller});

  @override
  State<MorningBriefScreen> createState() => _MorningBriefScreenState();
}

class _MorningBriefScreenState extends State<MorningBriefScreen> {
  bool _demo = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.loadMorningBrief(demo: _demo);
    });
  }

  Future<void> _reload() => widget.controller.loadMorningBrief(demo: _demo);

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Morning Brief'),
        backgroundColor: const Color(0xFF0F1524),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: c.morningBriefLoading ? null : _reload,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final brief = c.morningBrief;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '☀️ Subah ka brief, 30 second me',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  FilterChip(
                    label: const Text(
                      'Demo data',
                      style: TextStyle(fontSize: 12),
                    ),
                    selected: _demo,
                    onSelected: (v) {
                      setState(() => _demo = v);
                      widget.controller.loadMorningBrief(demo: v);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              const Text(
                'Important pehle, promo side me. OTP/banking details '
                'hamesha masked rehte hain.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF94A3B8)),
              ),
              const SizedBox(height: 14),
              if (c.morningBriefLoading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 32),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (brief == null)
                _emptyState(c)
              else ...[
                _scriptCard(c, brief),
                const SizedBox(height: 14),
                _countsRow(brief),
                const SizedBox(height: 14),
                if (!c.permissions.notificationListener && !_demo)
                  _permissionHint(c),
                _section(
                  title: 'Important',
                  icon: Icons.priority_high_rounded,
                  color: const Color(0xFFFBBF24),
                  items: brief.triage.important,
                  emptyText: 'Koi important notification nahi hai.',
                ),
                _section(
                  title: 'Creator alerts',
                  icon: Icons.video_library_rounded,
                  color: const Color(0xFF38BDF8),
                  items: brief.triage.creatorAlerts,
                  emptyText: 'Creator alerts nahi hain.',
                ),
                _remindersSection(brief),
                _section(
                  title: 'Baaki sab',
                  icon: Icons.inbox_rounded,
                  color: const Color(0xFF94A3B8),
                  items: brief.triage.normal,
                  emptyText: 'Baaki kuch nahi hai.',
                ),
                if (brief.includePromo)
                  _section(
                    title: 'Promo / Spam',
                    icon: Icons.campaign_outlined,
                    color: const Color(0xFF64748B),
                    items: brief.triage.promo,
                    emptyText: 'Promo notifications nahi hain.',
                  )
                else if (brief.triage.promo.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Text(
                      '${brief.triage.promo.length} promo/spam '
                      'notifications side me rakhe hain '
                      '(Settings se dikha sakte ho).',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }

  Widget _emptyState(AgentController c) {
    return Column(
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 24),
          child: Text(
            'Brief load nahi hua. Refresh dabao, ya Demo data on karke '
            'sample brief dekho.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF94A3B8)),
          ),
        ),
        FilledButton.icon(
          onPressed: _reload,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Brief banao'),
        ),
      ],
    );
  }

  Widget _scriptCard(AgentController c, MorningBrief brief) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF131A2B),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF283548)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.wb_sunny_rounded,
                color: Color(0xFFFBBF24),
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  brief.isDemo ? 'Demo Morning Brief' : 'Aaj ka Morning Brief',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (brief.batteryPercent != null)
                Chip(
                  avatar: Icon(
                    brief.isCharging == true
                        ? Icons.battery_charging_full_rounded
                        : Icons.battery_std_rounded,
                    size: 16,
                  ),
                  label: Text(
                    '${brief.batteryPercent}%',
                    style: const TextStyle(fontSize: 12),
                  ),
                  visualDensity: VisualDensity.compact,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            brief.spokenScript,
            style: const TextStyle(fontSize: 14, height: 1.45),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () async {
                  await c.speakMorningBrief(demo: _demo);
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        c.isSessionActive
                            ? 'Rose brief suna rahi hai'
                            : 'Brief ready hai — orb tap karke voice session '
                                  'me sun sakte ho',
                      ),
                    ),
                  );
                },
                icon: const Icon(Icons.record_voice_over_rounded, size: 18),
                label: const Text('Brief sunao'),
              ),
              FilledButton.tonalIcon(
                onPressed: c.morningBriefLoading ? null : _reload,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Refresh'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _countsRow(MorningBrief brief) {
    final t = brief.triage;
    Widget chip(String label, int count, Color color) {
      return Chip(
        label: Text('$label: $count', style: const TextStyle(fontSize: 12)),
        side: BorderSide(color: color.withValues(alpha: 0.6)),
        visualDensity: VisualDensity.compact,
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        chip('Kul', t.totalSeen, const Color(0xFF38BDF8)),
        chip('Important', t.important.length, const Color(0xFFFBBF24)),
        chip('Creator', t.creatorAlerts.length, const Color(0xFF38BDF8)),
        chip('Normal', t.normal.length, const Color(0xFF94A3B8)),
        chip('Promo', t.promo.length, const Color(0xFF64748B)),
      ],
    );
  }

  Widget _permissionHint(AgentController c) {
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF422006).withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.notifications_off_outlined,
            color: Color(0xFFFBBF24),
            size: 20,
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Text(
              'Notification access OFF hai, isliye asli notifications '
              'nahi dikhenge. Permissions me Notification Listener ON karo.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFFFEF3C7)),
            ),
          ),
          TextButton(
            onPressed: () => c.openPermissionSettings('notification_listener'),
            child: const Text('Setup'),
          ),
        ],
      ),
    );
  }

  Widget _section({
    required String title,
    required IconData icon,
    required Color color,
    required List<TriagedNotification> items,
    required String emptyText,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(icon, color: color, size: 18),
              const SizedBox(width: 8),
              Text(
                title,
                style: const TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(width: 6),
              Text(
                '(${items.length})',
                style: const TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          ),
        ),
        if (items.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              emptyText,
              style: const TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
          )
        else
          for (final item in items) _itemTile(item),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _remindersSection(MorningBrief brief) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: Row(
            children: [
              Icon(Icons.alarm_rounded, color: Color(0xFF34D399), size: 18),
              SizedBox(width: 8),
              Text(
                'Reminders',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
        if (brief.reminders.isEmpty)
          const Padding(
            padding: EdgeInsets.only(bottom: 8),
            child: Text(
              'Aaj koi reminder nahi hai.',
              style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)),
            ),
          )
        else
          for (final reminder in brief.reminders)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(
                Icons.alarm_rounded,
                color: Color(0xFF34D399),
                size: 20,
              ),
              title: Text(
                reminder.title,
                style: const TextStyle(fontSize: 13.5),
              ),
              subtitle: reminder.timeLabel.isEmpty
                  ? null
                  : Text(
                      reminder.timeLabel,
                      style: const TextStyle(fontSize: 12),
                    ),
            ),
        const SizedBox(height: 6),
      ],
    );
  }

  Widget _itemTile(TriagedNotification item) {
    final n = item.notification;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF131A2B),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF283548)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${n.displayApp}'
                  '${item.groupCount > 1 ? ' • ${item.groupCount} messages' : ''}',
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF38BDF8),
                  ),
                ),
              ),
              Chip(
                label: Text(
                  '${item.score}',
                  style: const TextStyle(fontSize: 11),
                ),
                visualDensity: VisualDensity.compact,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
            ],
          ),
          if (item.safeTitle.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              item.safeTitle,
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          if (item.safeText.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              item.safeText,
              style: const TextStyle(
                fontSize: 12.5,
                color: Color(0xFFCBD5E1),
                height: 1.35,
              ),
            ),
          ],
          const SizedBox(height: 6),
          Text(
            item.reasons.join(' • '),
            style: const TextStyle(fontSize: 11, color: Color(0xFF64748B)),
          ),
        ],
      ),
    );
  }
}
