import 'package:material_ui/material_ui.dart';

import '../../models/agent_models.dart';
import '../../state/agent_controller.dart';
import '../widgets/voice_orb.dart';
import 'credential_locker_screen.dart';
import 'handoff_screen.dart';
import 'macros_screen.dart';
import 'mcp_screen.dart';
import 'memory_manager_screen.dart';
import 'morning_brief_screen.dart';
import 'offline_hinglish_screen.dart';
import 'vision_screen.dart';

class AgentHomeScreen extends StatefulWidget {
  final AgentController controller;
  final VoidCallback onOpenPermissions;
  final VoidCallback onOpenSettings;

  const AgentHomeScreen({
    super.key,
    required this.controller,
    required this.onOpenPermissions,
    required this.onOpenSettings,
  });

  @override
  State<AgentHomeScreen> createState() => _AgentHomeScreenState();
}

class _AgentHomeScreenState extends State<AgentHomeScreen> {
  final TextEditingController _textController = TextEditingController();
  int _feedTab = 0; // 0 = Transcript, 1 = Actions

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _sendPrompt() {
    final txt = _textController.text.trim();
    if (txt.isEmpty) return;
    widget.controller.sendTextCommand(txt);
    _textController.clear();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final hasKey = c.settings.apiKey.trim().isNotEmpty;
    final perms = c.permissions;

    return SafeArea(
      child: Column(
        children: [
          // Header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFF334155)),
                  ),
                  child: const Icon(
                    Icons.auto_awesome_rounded,
                    color: Color(0xFF38BDF8),
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Rose Live Agent',
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2,
                        ),
                      ),
                      Text(
                        c.settings.modelId,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                    ],
                  ),
                ),
                if (c.transcripts.isNotEmpty || c.actions.isNotEmpty)
                  IconButton(
                    tooltip: 'Clear logs',
                    onPressed: c.clearLogs,
                    icon: const Icon(
                      Icons.delete_sweep_outlined,
                      color: Color(0xFF94A3B8),
                    ),
                  ),
              ],
            ),
          ),

          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final feedWidget = _feedTab == 0
                    ? _buildTranscriptList(c)
                    : _buildActionsList(c);
                final middleChildren = <Widget>[
                  // Setup Warning Banner if API key or Accessibility missing
                  if (!hasKey || !perms.coreReady)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF422006)
                              .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: const Color(0xFFF59E0B)
                                .withValues(alpha: 0.45),
                          ),
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.warning_amber_rounded,
                              color: Color(0xFFFBBF24),
                              size: 20,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                !hasKey
                                    ? 'Gemini API key add karein (Settings mein).'
                                    : 'Full phone control ke liye Mic & Accessibility enable karein.',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: Color(0xFFFEF3C7),
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: !hasKey
                                  ? widget.onOpenSettings
                                  : widget.onOpenPermissions,
                              child: Text(!hasKey ? 'Settings' : 'Setup'),
                            ),
                          ],
                        ),
                      ),
                    ),

                  if (c.lastError != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFF450A0A)
                              .withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: const Color(0xFFEF4444)
                                .withValues(alpha: 0.5),
                          ),
                        ),
                        child: Text(
                          c.lastError!,
                          style: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFFFECACA),
                          ),
                        ),
                      ),
                    ),

                  // Voice Orb + Controls
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Column(
                      children: [
                        VoiceOrb(
                          state: c.sessionState,
                          micAmplitude: c.micAmplitude,
                          speakerAmplitude: c.speakerAmplitude,
                          onTap: () {
                            if (c.isSessionActive) {
                              c.stopSession();
                            } else {
                              c.startSession();
                            }
                          },
                        ),
                        const SizedBox(height: 6),
                        Text(
                          c.statusMessage ??
                              (c.isSessionActive
                                  ? 'Active'
                                  : 'Tap orb to start Voice-to-Voice Control'),
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: Color(0xFFCBD5E1),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed: c.isSessionActive
                                  ? c.toggleMute
                                  : null,
                              icon: Icon(
                                c.isMuted
                                    ? Icons.mic_off_rounded
                                    : Icons.mic_rounded,
                                size: 18,
                              ),
                              label: Text(c.isMuted ? 'Muted' : 'Mic On'),
                            ),
                            FilledButton.tonalIcon(
                              onPressed: () {
                                c.updateSettings(
                                  c.settings.copyWith(
                                    speakerphone: !c.settings.speakerphone,
                                  ),
                                );
                              },
                              icon: Icon(
                                c.settings.speakerphone
                                    ? Icons.volume_up_rounded
                                    : Icons.hearing_rounded,
                                size: 18,
                              ),
                              label: Text(
                                c.settings.speakerphone
                                  ? 'Speaker'
                                    : 'Earpiece',
                              ),
                            ),
                            FilledButton.tonalIcon(
                              style: c.cameraVisionActive
                                  ? FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFF0284C7),
                                      foregroundColor: Colors.white,
                                    )
                                  : null,
                              onPressed: () async {
                                if (!c.isSessionActive) {
                                  await c.startSession();
                                }
                                if (context.mounted) {
                                  final res = await c.setCameraVision(
                                    !c.cameraVisionActive,
                                    facing: c.cameraFacing,
                                  );
                                  if (res['ok'] != true && context.mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                        content: Text(
                                            res['error']?.toString() ??
                                              'Camera failed',
                                        ),
                                      ),
                                    );
                                  }
                                }
                              },
                              icon: Icon(
                                c.cameraVisionActive
                                    ? Icons.videocam_rounded
                                    : Icons.videocam_outlined,
                                size: 18,
                              ),
                              label: Text(
                                c.cameraVisionActive ? 'Cam ON' : 'Camera',
                              ),
                            ),
                            FilterChip(
                              label: const Text(
                                'Live Screen',
                                style: TextStyle(fontSize: 12),
                              ),
                              avatar: Icon(
                                Icons.screen_share_outlined,
                                size: 16,
                                color: c.settings.continuousScreenStream
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFF94A3B8),
                              ),
                              selected: c.settings.continuousScreenStream,
                              onSelected: (v) {
                                c.updateSettings(
                                  c.settings.copyWith(
                                    continuousScreenStream: v,
                                  ),
                                );
                              },
                            ),
                            if (c.isSessionActive)
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFFDC2626),
                                  foregroundColor: Colors.white,
                                ),
                                onPressed: () => c.stopSession(),
                                icon: const Icon(Icons.stop_rounded, size: 18),
                                label: const Text('Stop'),
                              ),
                          ],
                        ),
                        if (c.cameraVisionActive) ...[
                          const SizedBox(height: 8),
                          Container(
                            margin: const EdgeInsets.symmetric(horizontal: 16),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: const Color(0xFF131A2B),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  color: const Color(0xFF38BDF8)
                                    .withValues(alpha: 0.5),
                              ),
                            ),
                            child: Row(
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: c.lastCameraFrame != null
                                      ? Image.memory(
                                          c.lastCameraFrame!,
                                          width: 72,
                                          height: 54,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                        )
                                      : Container(
                                          width: 72,
                                          height: 54,
                                          color: const Color(0xFF0B0F19),
                                          child: const Icon(
                                              Icons.camera_alt_rounded,
                                            size: 20,
                                          ),
                                        ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    'Live Camera Vision (${c.cameraFacing}) streaming to Rose...',
                                    style: const TextStyle(
                                        fontSize: 12,
                                      color: Color(0xFFCBD5E1),
                                    ),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Switch camera',
                                  onPressed: c.switchCameraFacing,
                                  icon: const Icon(
                                    Icons.cameraswitch_rounded,
                                    size: 20,
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Close camera',
                                  onPressed: () => c.setCameraVision(false),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    size: 20,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),

                  // Quick command chips (works with Gemini Voice when ON, or Mercury LLM when Voice is OFF)
                  SizedBox(
                    height: 38,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      children: [
                        _quickChip('Morning brief sunao'),
                        _quickChip('Screen dekho'),
                        _quickChip('WhatsApp kholo'),
                        _quickChip('Notifications padho'),
                        _quickChip('Battery status batao'),
                        _quickChip('Flashlight ON karo'),
                      ],
                    ),
                  ),

                  const SizedBox(height: 6),

                  // Morning Brief card (Update 2)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: Color(0xFF283548)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: const Icon(
                          Icons.wb_sunny_rounded,
                          color: Color(0xFFFBBF24),
                        ),
                        title: const Text(
                          'Morning Brief',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          c.morningBrief == null
                              ? '40 notifications, 30 second me — '
                                  'important pehle, promo side me'
                              : '${c.morningBrief!.triage.totalSeen} '
                                  'notifications • '
                                  '${c.morningBrief!.triage.important.length} '
                                  'important • '
                                  '${c.morningBrief!.triage.creatorAlerts.length} '
                                  'creator alerts',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => MorningBriefScreen(controller: c),
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Offline Hinglish card (Update 3)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: c.offlineModeActive
                              ? const Color(0xFFF59E0B)
                              : const Color(0xFF283548),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Icon(
                          c.offlineModeActive
                              ? Icons.airplanemode_active_rounded
                              : Icons.offline_bolt_rounded,
                          color: c.offlineModeActive
                              ? const Color(0xFFFBBF24)
                              : const Color(0xFF38BDF8),
                        ),
                        title: Row(
                          children: [
                            const Text(
                              'Offline Hinglish Mode',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (c.offlineModeActive) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF59E0B),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'OFFLINE',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF1C1005),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          c.offlineListening
                              ? 'Sun rahi hoon... Hinglish me boliye'
                              : c.offlineModeActive
                                  ? 'Internet band hai — "torch jalao", '
                                      '"alarm lagao" on-device chalega'
                                  : 'Internet band hote hi apne aap on: '
                                      'torch, alarm, app, brief — bina net',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  OfflineHinglishScreen(controller: c),
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                  const SizedBox(height: 10),

                  // Macros & Skills card (Update 4)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: c.macroRecording
                              ? const Color(0xFFEF4444)
                              : const Color(0xFF283548),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Icon(
                          c.macroRecording
                              ? Icons.fiber_manual_record_rounded
                              : Icons.bolt_rounded,
                          color: c.macroRecording
                              ? const Color(0xFFF87171)
                              : const Color(0xFFA78BFA),
                        ),
                        title: const Text(
                          'Macros & Skills',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: Text(
                          c.macroRecording
                              ? 'Recording ON hai — taps capture ho rahe hain'
                              : c.runningMacroId != null
                                  ? (c.macroProgress ?? 'Macro chal raha hai...')
                                  : c.recordedMacros.isEmpty
                                      ? 'Ek baar sikha do, Rose hamesha yaad rakhegi'
                                      : '${c.recordedMacros.length} macros — naam bolo, Rose chala degi',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => MacrosScreen(controller: c),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // MCP card (Update 5)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: c.mcpServerRunning
                              ? const Color(0xFF34D399)
                              : const Color(0xFF283548),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Icon(
                          Icons.hub_rounded,
                          color: c.mcpServerRunning
                              ? const Color(0xFF34D399)
                              : const Color(0xFFA78BFA),
                        ),
                        title: Row(
                          children: [
                            const Text(
                              'MCP — PC ↔ Rose',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (c.mcpServerRunning) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF34D399),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'SERVER ON',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF052E1B),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          c.mcpServerRunning
                              ? 'PC se control ON hai: ${c.mcpServerUrl}'
                              : c.mcpServers.isEmpty
                                  ? 'PC wala AI phone ko bole, Rose bahar ke tools use kare'
                                  : '${c.mcpServers.length} external MCP server jude hain',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => McpScreen(controller: c),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Memory Manager card (Update 6)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: Color(0xFF283548)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: const Icon(
                          Icons.auto_stories_rounded,
                          color: Color(0xFFF472B6),
                        ),
                        title: const Text(
                          'Rose ki Yaadein',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: const Text(
                          'Kya yaad hai, badlo ya bhool jao — encrypted backup ke saath',
                          style: TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  MemoryManagerScreen(controller: c),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Phone ↔ PC handoff card (Update 7)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: c.handoffRunning
                              ? const Color(0xFF34D399)
                              : const Color(0xFF283548),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Icon(
                          Icons.swap_horiz_rounded,
                          color: c.handoffRunning
                              ? const Color(0xFF34D399)
                              : const Color(0xFF38BDF8),
                        ),
                        title: Row(
                          children: [
                            const Text(
                              'Phone ↔ PC',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (c.handoffRunning) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF34D399),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Text(
                                  'ON',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF052E1B),
                                  ),
                                ),
                              ),
                            ],
                            if (c.handoffUnreadCount > 0) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFFF472B6),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${c.handoffUnreadCount} naya',
                                  style: const TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: Color(0xFF2B0A1B),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          c.handoffRinging
                              ? 'Phone baj raha hai — band karne ke liye kholo'
                              : c.handoffRunning
                              ? 'PC se jude ho: ${c.handoffUrl}'
                              : 'Clipboard, file, link PC se badlo — '
                                    'PC se phone bhi bajao',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => HandoffScreen(controller: c),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Vision snapshot card (Update 8)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: const BorderSide(color: Color(0xFF283548)),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: const Icon(
                          Icons.visibility_rounded,
                          color: Color(0xFF38BDF8),
                        ),
                        title: const Text(
                          'Rose ki Aankhein',
                          style: TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        subtitle: const Text(
                          'Ye kya hai, photo padho, translate, document '
                          'samjhao — ek photo, ek jawab',
                          style: TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () {
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => VisionScreen(controller: c),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Credential Locker card (Update 9)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Material(
                      color: const Color(0xFF131A2B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                        side: BorderSide(
                          color: c.vaultUnlocked
                              ? const Color(0xFF34D399)
                              : const Color(0xFF283548),
                        ),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: ListTile(
                        leading: Icon(
                          c.vaultUnlocked
                              ? Icons.lock_open_rounded
                              : Icons.lock_rounded,
                          color: c.vaultUnlocked
                              ? const Color(0xFF34D399)
                              : const Color(0xFFFBBF24),
                        ),
                        title: Row(
                          children: [
                            const Text(
                              'Credential Locker',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: c.vaultUnlocked
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFF334155),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                !c.vaultExists
                                    ? 'SETUP'
                                    : c.vaultUnlocked
                                    ? 'UNLOCKED'
                                    : 'LOCKED',
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                  color: c.vaultUnlocked
                                      ? const Color(0xFF052E1B)
                                      : const Color(0xFFE2E8F0),
                                ),
                              ),
                            ),
                          ],
                        ),
                        subtitle: Text(
                          !c.vaultExists
                              ? 'Passwords save karo — Rose bharegi, dekhegi nahi'
                              : '${c.vaultEntryCount} logins saved — '
                                    '"password bhar do" bolo',
                          style: const TextStyle(fontSize: 12),
                        ),
                        trailing: const Icon(
                          Icons.chevron_right_rounded,
                          color: Color(0xFF64748B),
                        ),
                        onTap: () async {
                          await Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  CredentialLockerScreen(controller: c),
                            ),
                          );
                          await c.refreshVaultState();
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),

                  // Feed Toggle (Transcript vs Actions)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: SegmentedButton<int>(
                      segments: [
                        ButtonSegment(
                          value: 0,
                          icon: const Icon(
                            Icons.chat_bubble_outline_rounded,
                            size: 16,
                          ),
                          label: Text('Voice Log (${c.transcripts.length})'),
                        ),
                        ButtonSegment(
                          value: 1,
                          icon: const Icon(Icons.terminal_rounded, size: 16),
                          label: Text('Actions (${c.actions.length})'),
                        ),
                      ],
                      selected: {_feedTab},
                      onSelectionChanged: (sel) =>
                          setState(() => _feedTab = sel.first),
                    ),
                  ),

                  const SizedBox(height: 8),
                ];

                final compact = constraints.maxHeight < 500;
                if (compact) {
                  return SingleChildScrollView(
                    child: Column(
                      children: [
                        ...middleChildren,
                        SizedBox(height: 180, child: feedWidget),
                      ],
                    ),
                  );
                }

                return Column(
                  children: [
                    ...middleChildren,
                    Expanded(child: feedWidget),
                  ],
                );
              },
            ),
          ),

          // Always-Available Text Input Bar (Gemini Live when Voice ON, Inception Mercury when Voice OFF)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _textController,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _sendPrompt(),
                    decoration: InputDecoration(
                      hintText: c.offlineModeActive
                          ? 'Offline Hinglish: "torch jalao"'
                          : c.isSessionActive
                              ? 'Type command (Gemini Voice)...'
                              : 'Type task via ${c.settings.inceptionModelId} (No Voice)...',
                      isDense: true,
                      filled: true,
                      fillColor: const Color(0xFF131A2B),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(24),
                        borderSide: const BorderSide(color: Color(0xFF334155)),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                c.isRunningTextTask
                    ? const SizedBox(
                        width: 40,
                        height: 40,
                        child: Padding(
                          padding: EdgeInsets.all(8),
                          child: CircularProgressIndicator(strokeWidth: 2.5),
                        ),
                      )
                    : IconButton.filled(
                        onPressed: _sendPrompt,
                        icon: const Icon(Icons.send_rounded),
                      ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _quickChip(String label) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ActionChip(
        label: Text(label, style: const TextStyle(fontSize: 12)),
        onPressed: () => widget.controller.sendTextCommand(label),
      ),
    );
  }

  Widget _buildTranscriptList(AgentController c) {
    if (c.transcripts.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 28),
          child: Text(
            'Orb tap karke Live Voice session start karein.\nExample: "WhatsApp kholo", "YouTube pe song chalao", "Screen pe kya hai?"',
            textAlign: TextAlign.center,
            style: TextStyle(color: Color(0xFF64748B), fontSize: 13.5),
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      itemCount: c.transcripts.length,
      itemBuilder: (context, idx) {
        final item = c.transcripts[idx];
        final isUser = item.speaker == TranscriptSpeaker.user;
        final isSys = item.speaker == TranscriptSpeaker.system;

        if (isSys) {
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Center(
              child: Text(
                item.text,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: Color(0xFF94A3B8),
                ),
              ),
            ),
          );
        }

        return Align(
          alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.78,
            ),
            decoration: BoxDecoration(
              color: isUser
                  ? const Color(0xFF1D4ED8).withValues(alpha: 0.35)
                  : const Color(0xFF131A2B),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: isUser
                    ? const Color(0xFF3B82F6).withValues(alpha: 0.45)
                    : const Color(0xFF283548),
              ),
            ),
            child: Text(
              item.text,
              style: const TextStyle(fontSize: 13.5, height: 1.35),
            ),
          ),
        );
      },
    );
  }

  Widget _buildActionsList(AgentController c) {
    if (c.actions.isEmpty) {
      return const Center(
        child: Text(
          'Agent device actions yahan dikhenge.',
          style: TextStyle(color: Color(0xFF64748B), fontSize: 13.5),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      itemCount: c.actions.length,
      itemBuilder: (context, idx) {
        final act = c.actions[idx];
        Color badgeColor;
        IconData icon;
        switch (act.status) {
          case ActionStatus.running:
            badgeColor = const Color(0xFFF59E0B);
            icon = Icons.hourglass_top_rounded;
            break;
          case ActionStatus.success:
            badgeColor = const Color(0xFF10B981);
            icon = Icons.check_circle_outline_rounded;
            break;
          case ActionStatus.failed:
            badgeColor = const Color(0xFFEF4444);
            icon = Icons.error_outline_rounded;
            break;
          case ActionStatus.denied:
            badgeColor = const Color(0xFFF59E0B);
            icon = Icons.do_not_disturb_on_outlined;
            break;
          case ActionStatus.blocked:
            badgeColor = const Color(0xFFEF4444);
            icon = Icons.block_rounded;
            break;
        }

        return Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF131A2B),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFF233044)),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: badgeColor, size: 18),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      act.toolName,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 13,
                        color: Color(0xFFE2E8F0),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      act.argsSummary,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                    if (act.resultSummary != null) ...[
                      const SizedBox(height: 4),
                      Text(
                        act.resultSummary!,
                        style: TextStyle(fontSize: 11.5, color: badgeColor),
                      ),
                    ],
                    if (act.beforeShot != null || act.afterShot != null) ...[
                      const SizedBox(height: 8),
                      InkWell(
                        onTap: () => _showActionShotsDialog(act),
                        borderRadius: BorderRadius.circular(8),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (act.beforeShot != null)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.memory(
                                  act.beforeShot!,
                                  width: 44,
                                  height: 76,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            if (act.beforeShot != null && act.afterShot != null)
                              const Padding(
                                padding: EdgeInsets.symmetric(horizontal: 6),
                                child: Icon(
                                  Icons.arrow_forward_rounded,
                                  size: 14,
                                  color: Color(0xFF94A3B8),
                                ),
                              ),
                            if (act.afterShot != null)
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: Image.memory(
                                  act.afterShot!,
                                  width: 44,
                                  height: 76,
                                  fit: BoxFit.cover,
                                ),
                              ),
                            const SizedBox(width: 8),
                            const Text(
                              'Tap to inspect',
                              style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF38BDF8),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showActionShotsDialog(ActionLogEntry act) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF131A2B),
        title: Text(act.toolName, style: const TextStyle(fontSize: 15)),
        content: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              if (act.beforeShot != null)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'Before',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Image.memory(
                      act.beforeShot!,
                      width: 150,
                      fit: BoxFit.contain,
                    ),
                  ],
                ),
              if (act.beforeShot != null && act.afterShot != null)
                const SizedBox(width: 12),
              if (act.afterShot != null)
                Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'After',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF34D399),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Image.memory(
                      act.afterShot!,
                      width: 150,
                      fit: BoxFit.contain,
                    ),
                  ],
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }
}
