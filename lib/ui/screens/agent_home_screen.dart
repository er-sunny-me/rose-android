import 'package:material_ui/material_ui.dart';

import '../../models/agent_models.dart';
import '../../state/agent_controller.dart';
import '../glass.dart';
import '../widgets/voice_orb.dart';
import 'credential_locker_screen.dart';
import 'handoff_screen.dart';
import 'macros_screen.dart';
import 'mcp_screen.dart';
import 'memory_manager_screen.dart';
import 'morning_brief_screen.dart';
import 'offline_hinglish_screen.dart';
import 'vision_screen.dart';

/// Home (Update 10, final): text + voice only, ChatGPT-clean.
///
/// Minimal top bar, glowing orb + greeting (or the chat transcript once a
/// conversation starts), floating glass composer. Every feature lives in
/// the "+" glass sheet so home stays clear. Layout contract that fixes the
/// yellow overflow stripes: top bar and composer are fixed, the middle
/// area always scrolls — small screens, large fonts and the open keyboard
/// can never overflow.
class AgentHomeScreen extends StatefulWidget {
  final AgentController controller;
  final VoidCallback onOpenPermissions;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenMemory;

  const AgentHomeScreen({
    super.key,
    required this.controller,
    required this.onOpenPermissions,
    required this.onOpenSettings,
    required this.onOpenMemory,
  });

  @override
  State<AgentHomeScreen> createState() => _AgentHomeScreenState();
}

class _AgentHomeScreenState extends State<AgentHomeScreen> {
  final TextEditingController _textController = TextEditingController();
  int _feedTab = 0; // 0 = Transcript, 1 = Actions
  final ScrollController _scrollController = ScrollController();
  bool _hasText = false;

  @override
  void initState() {
    super.initState();
    _textController.addListener(() {
      final has = _textController.text.trim().isNotEmpty;
      if (has != _hasText) setState(() => _hasText = has);
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  void _sendPrompt() {
    final txt = _textController.text.trim();
    if (txt.isEmpty) return;
    widget.controller.sendTextCommand(txt);
    _textController.clear();
  }

  void _push(Widget screen, [BuildContext? sheetContext]) {
    if (sheetContext != null) Navigator.of(sheetContext).pop();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final hasKey = c.settings.apiKey.trim().isNotEmpty;
    final conversationActive =
        c.isSessionActive ||
        c.isRunningTextTask ||
        c.transcripts.isNotEmpty ||
        c.actions.isNotEmpty;

    return GlassBackground(
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            _topBar(c),
            if (!hasKey)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                child: _warningBanner(c, hasKey),
              ),
            if (c.lastError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: _errorBanner(c.lastError!),
              ),
            Expanded(
              child: conversationActive ? _chatArea(c) : _greetingArea(c),
            ),
            if (c.isSessionActive) ...[
              _controlButtons(c),
              if (c.cameraVisionActive)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                  child: _cameraCard(c),
                ),
              const SizedBox(height: 8),
            ],
            _composer(c),
          ],
        ),
      ),
    );
  }

  Widget _greetingArea(AgentController c) {
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                VoiceOrb(
                  state: c.sessionState,
                  micAmplitude: c.micAmplitude,
                  speakerAmplitude: c.speakerAmplitude,
                  offline: c.offlineModeActive,
                  size: 168,
                  onTap: () => c.startSession(),
                ),
                const SizedBox(height: 26),
                const Text(
                  "Hello, I'm Rose",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 0.2,
                    color: RoseColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  c.offlineModeActive
                      ? "I'm offline — speak or type, I'll handle it without internet"
                      : "Speak or type, I'll get it done",
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    color: RoseColors.textSecondary,
                  ),
                ),
                if (c.statusMessage != null) ...[
                  const SizedBox(height: 14),
                  Text(
                    c.statusMessage!,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: RoseColors.textMuted,
                    ),
                  ),
                ],
                // Keep the greeting in the upper-middle like the mockup.
                SizedBox(height: constraints.maxHeight * 0.16),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _chatArea(AgentController c) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          child: Row(
            children: [
              VoiceOrb(
                state: c.sessionState,
                micAmplitude: c.micAmplitude,
                speakerAmplitude: c.speakerAmplitude,
                offline: c.offlineModeActive,
                size: 64,
                onTap: () {
                  if (c.isSessionActive) {
                    c.stopSession();
                  } else {
                    c.startSession();
                  }
                },
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  c.statusMessage ??
                      (c.isSessionActive
                          ? 'Rose is listening...'
                          : "Speak or type, I'll get it done"),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: RoseColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: _feedToggle(c),
        ),
        const SizedBox(height: 6),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _feedTab == 0
                ? _buildTranscriptList(c)
                : _buildActionsList(c),
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- top bar
  Widget _topBar(AgentController c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 10, 10, 2),
      child: Row(
        children: [
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [RoseColors.rose, RoseColors.violet, RoseColors.indigo],
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
              boxShadow: [
                BoxShadow(
                  color: RoseColors.rose.withValues(alpha: 0.4),
                  blurRadius: 16,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: const Icon(
              Icons.local_florist_rounded,
              color: Color(0xFFFBCFE8),
              size: 21,
            ),
          ),
          const SizedBox(width: 12),
          const Text(
            'Rose',
            style: TextStyle(
              fontSize: 21,
              fontWeight: FontWeight.w700,
              letterSpacing: 0.2,
              color: RoseColors.textPrimary,
            ),
          ),
          const Spacer(),
          if (c.transcripts.isNotEmpty || c.actions.isNotEmpty)
            IconButton(
              tooltip: 'Clear logs',
              onPressed: c.clearLogs,
              icon: const Icon(
                Icons.delete_sweep_outlined,
                color: RoseColors.textSecondary,
              ),
            ),
          IconButton(
            tooltip: 'Settings',
            onPressed: widget.onOpenSettings,
            icon: const Icon(
              Icons.settings_outlined,
              color: RoseColors.textSecondary,
              size: 26,
            ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------- banners
  Widget _warningBanner(AgentController c, bool hasKey) {
    return GlassSurface(
      radius: 18,
      tint: RoseColors.amber,
      borderColor: RoseColors.amber.withValues(alpha: 0.35),
      padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            color: RoseColors.amber,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              !hasKey ? 'Add your Gemini API key in Settings.' : 'Enable Mic & Accessibility for full phone control.',
              style: const TextStyle(fontSize: 12.5, color: Color(0xFFFEF3C7)),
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
    );
  }

  Widget _errorBanner(String error) {
    return GlassSurface(
      radius: 18,
      tint: const Color(0xFFEF4444),
      borderColor: const Color(0xFFEF4444).withValues(alpha: 0.4),
      padding: const EdgeInsets.all(12),
      child: Text(
        error,
        style: const TextStyle(fontSize: 12, color: Color(0xFFFECACA)),
      ),
    );
  }

  Widget _controlButtons(AgentController c) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 10,
      runSpacing: 10,
      children: [
        _GlassRoundButton(
          icon: c.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
          label: c.isMuted ? 'Muted' : 'Mic On',
          active: c.isSessionActive && !c.isMuted,
          onPressed: c.isSessionActive ? c.toggleMute : null,
        ),
        _GlassRoundButton(
          icon: c.settings.speakerphone
              ? Icons.volume_up_rounded
              : Icons.hearing_rounded,
          label: c.settings.speakerphone ? 'Speaker' : 'Earpiece',
          active: c.settings.speakerphone,
          onPressed: () {
            c.updateSettings(
              c.settings.copyWith(speakerphone: !c.settings.speakerphone),
            );
          },
        ),
        _GlassRoundButton(
          icon: c.cameraVisionActive
              ? Icons.videocam_rounded
              : Icons.videocam_outlined,
          label: c.cameraVisionActive ? 'Cam ON' : 'Camera',
          active: c.cameraVisionActive,
          onPressed: () async {
            if (!c.isSessionActive) {
              await c.startSession();
            }
            if (mounted) {
              final res = await c.setCameraVision(
                !c.cameraVisionActive,
                facing: c.cameraFacing,
              );
              if (res['ok'] != true && mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(res['error']?.toString() ?? 'Camera failed'),
                  ),
                );
              }
            }
          },
        ),
        _GlassRoundButton(
          icon: Icons.screen_share_outlined,
          label: 'Live Screen',
          active: c.settings.continuousScreenStream,
          onPressed: () {
            c.updateSettings(
              c.settings.copyWith(
                continuousScreenStream: !c.settings.continuousScreenStream,
              ),
            );
          },
        ),
        if (c.isSessionActive)
          _GlassRoundButton(
            icon: Icons.stop_rounded,
            label: 'Stop',
            active: true,
            danger: true,
            onPressed: () => c.stopSession(),
          ),
      ],
    );
  }

  Widget _cameraCard(AgentController c) {
    return GlassSurface(
      radius: 20,
      borderColor: RoseColors.cyan.withValues(alpha: 0.4),
      padding: const EdgeInsets.all(10),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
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
                    color: RoseColors.midnight,
                    child: const Icon(Icons.camera_alt_rounded, size: 20),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Live camera vision (${c.cameraFacing}) streaming to Rose...',
              style: const TextStyle(
                fontSize: 12,
                color: RoseColors.textSecondary,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Switch camera',
            onPressed: c.switchCameraFacing,
            icon: const Icon(Icons.cameraswitch_rounded, size: 20),
          ),
          IconButton(
            tooltip: 'Close camera',
            onPressed: () => c.setCameraVision(false),
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
    );
  }

  // ----------------------------------------------------------------- chips
  Widget _quickChips(BuildContext sheetContext) {
    const labels = [
      ('Read my morning brief', Icons.auto_awesome_rounded),
      ('Look at my screen', Icons.smartphone_rounded),
      ('Open WhatsApp', Icons.chat_rounded),
      ('Read my notifications', Icons.notifications_rounded),
      ('Battery status', Icons.battery_charging_full_rounded),
      ('Turn on the flashlight', Icons.flashlight_on_rounded),
    ];
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: labels.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          return Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(999),
              onTap: () {
                Navigator.of(sheetContext).pop();
                widget.controller.sendTextCommand(labels[i].$1);
              },
              child: GlassSurface(
                radius: 999,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(labels[i].$2, size: 16, color: RoseColors.cyan),
                    const SizedBox(width: 7),
                    Text(
                      labels[i].$1,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: RoseColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ---------------------------------------------------------- feature cards
  List<Widget> _featureCards(AgentController c, BuildContext sheetContext) {
    final cards = <Widget>[
      _FeatureCard(
        icon: Icons.wb_sunny_rounded,
        gradient: const [Color(0xFFFBBF24), Color(0xFFF97316)],
        title: 'Morning Brief',
        subtitle: c.morningBrief == null
            ? '40 notifications in 30 seconds — important first, promos aside'
            : '${c.morningBrief!.triage.totalSeen} notifications • '
                  '${c.morningBrief!.triage.important.length} important • '
                  '${c.morningBrief!.triage.creatorAlerts.length} creator alerts',
        onTap: () => _push(MorningBriefScreen(controller: c), sheetContext),
      ),
      _FeatureCard(
        icon: c.offlineModeActive
            ? Icons.airplanemode_active_rounded
            : Icons.offline_bolt_rounded,
        gradient: const [Color(0xFF38BDF8), Color(0xFF6366F1)],
        title: 'Offline Mode',
        badges: [
          if (c.offlineModeActive)
            const GlassBadge(label: 'OFFLINE', color: RoseColors.amber),
        ],
        accentBorder: c.offlineModeActive
            ? RoseColors.amber.withValues(alpha: 0.55)
            : null,
        subtitle: c.offlineListening
            ? 'Listening... speak in English or Hinglish'
            : c.offlineModeActive
            ? 'No internet — torch, alarms and more still work on-device'
            : 'Turns on automatically without internet: torch, alarm, apps, brief',
        onTap: () => _push(OfflineHinglishScreen(controller: c), sheetContext),
      ),
      _FeatureCard(
        icon: c.macroRecording
            ? Icons.fiber_manual_record_rounded
            : Icons.bolt_rounded,
        gradient: const [Color(0xFFA78BFA), Color(0xFFF472B6)],
        title: 'Macros & Skills',
        accentBorder: c.macroRecording
            ? const Color(0xFFEF4444).withValues(alpha: 0.55)
            : null,
        subtitle: c.macroRecording
            ? 'Recording is ON — capturing your taps'
            : c.runningMacroId != null
            ? (c.macroProgress ?? 'Macro is running...')
            : c.recordedMacros.isEmpty
            ? 'Teach Rose once, she will remember forever'
            : '${c.recordedMacros.length} macros — say the name and Rose runs it',
        onTap: () => _push(MacrosScreen(controller: c), sheetContext),
      ),
      _FeatureCard(
        icon: Icons.hub_rounded,
        gradient: const [Color(0xFF34D399), Color(0xFF38BDF8)],
        title: 'MCP — PC ↔ Rose',
        badges: [
          if (c.mcpServerRunning)
            const GlassBadge(label: 'SERVER ON', color: RoseColors.mint),
        ],
        accentBorder: c.mcpServerRunning
            ? RoseColors.mint.withValues(alpha: 0.55)
            : null,
        subtitle: c.mcpServerRunning
            ? 'PC control is ON: ${c.mcpServerUrl}'
            : c.mcpServers.isEmpty
            ? 'Let your PC AI control the phone, and Rose use external tools'
            : '${c.mcpServers.length} external MCP servers connected',
        onTap: () => _push(McpScreen(controller: c), sheetContext),
      ),
      _FeatureCard(
        icon: Icons.auto_stories_rounded,
        gradient: const [Color(0xFFF472B6), Color(0xFFA78BFA)],
        title: "Rose's Memory",
        subtitle:
            'See, edit or erase what Rose remembers — with encrypted backup',
        onTap: () => _push(MemoryManagerScreen(controller: c), sheetContext),
      ),
      _FeatureCard(
        icon: Icons.swap_horiz_rounded,
        gradient: const [Color(0xFF38BDF8), Color(0xFF34D399)],
        title: 'Phone ↔ PC',
        badges: [
          if (c.handoffRunning)
            const GlassBadge(label: 'ON', color: RoseColors.mint),
          if (c.handoffUnreadCount > 0)
            GlassBadge(
              label: '${c.handoffUnreadCount} new',
              color: RoseColors.rose,
            ),
        ],
        accentBorder: c.handoffRunning
            ? RoseColors.mint.withValues(alpha: 0.55)
            : null,
        subtitle: c.handoffRinging
            ? 'Your phone is ringing — open to stop it'
            : c.handoffRunning
            ? 'Connected to PC: ${c.handoffUrl}'
            : 'Swap clipboard, files and links with your PC — even ring your phone',
        onTap: () => _push(HandoffScreen(controller: c), sheetContext),
      ),
      _FeatureCard(
        icon: Icons.visibility_rounded,
        gradient: const [Color(0xFF818CF8), Color(0xFF38BDF8)],
        title: "Rose's Eyes",
        subtitle: 'Identify, read, translate or explain a document — one photo, one answer',
        onTap: () => _push(VisionScreen(controller: c), sheetContext),
      ),
      _FeatureCard(
        icon: c.vaultUnlocked ? Icons.lock_open_rounded : Icons.lock_rounded,
        gradient: const [Color(0xFFFBBF24), Color(0xFFF472B6)],
        title: 'Credential Locker',
        badges: [
          GlassBadge(
            label: !c.vaultExists
                ? 'SETUP'
                : c.vaultUnlocked
                ? 'UNLOCKED'
                : 'LOCKED',
            color: c.vaultUnlocked ? RoseColors.mint : const Color(0xFF475569),
            foreground: c.vaultUnlocked ? null : const Color(0xFFE2E8F0),
          ),
        ],
        accentBorder: c.vaultUnlocked
            ? RoseColors.mint.withValues(alpha: 0.55)
            : null,
        subtitle: !c.vaultExists
            ? 'Save passwords — Rose fills them, never sees them'
            : '${c.vaultEntryCount} logins saved — say "fill my password"',
        onTap: () async {
          Navigator.of(sheetContext).pop();
          await Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => CredentialLockerScreen(controller: c),
            ),
          );
          await c.refreshVaultState();
        },
      ),
    ];
    return [
      for (var i = 0; i < cards.length; i++) ...[
        if (i > 0) const SizedBox(height: 11),
        cards[i],
      ],
    ];
  }

  // ------------------------------------------------------------------ feed
  Widget _feedToggle(AgentController c) {
    return SegmentedButton<int>(
      segments: [
        ButtonSegment(
          value: 0,
          icon: const Icon(Icons.chat_bubble_outline_rounded, size: 16),
          label: Text('Voice Log (${c.transcripts.length})'),
        ),
        ButtonSegment(
          value: 1,
          icon: const Icon(Icons.terminal_rounded, size: 16),
          label: Text('Actions (${c.actions.length})'),
        ),
      ],
      selected: {_feedTab},
      onSelectionChanged: (sel) => setState(() => _feedTab = sel.first),
    );
  }

  Widget _buildTranscriptList(AgentController c) {
    if (c.transcripts.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 28),
          child: Text(
            'Tap the orb to start a live voice session.\nTry: "Open WhatsApp", "Play a song on YouTube", "What is on my screen?"',
            textAlign: TextAlign.center,
            style: TextStyle(color: RoseColors.textMuted, fontSize: 13.5),
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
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
                  color: RoseColors.textMuted,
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
              gradient: isUser
                  ? LinearGradient(
                      colors: [
                        RoseColors.indigo.withValues(alpha: 0.55),
                        RoseColors.violet.withValues(alpha: 0.35),
                      ],
                    )
                  : null,
              color: isUser ? null : Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.only(
                topLeft: const Radius.circular(18),
                topRight: const Radius.circular(18),
                bottomLeft: Radius.circular(isUser ? 18 : 6),
                bottomRight: Radius.circular(isUser ? 6 : 18),
              ),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: Text(
              item.text,
              style: const TextStyle(
                fontSize: 13.5,
                height: 1.35,
                color: RoseColors.textPrimary,
              ),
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
          'Device actions will appear here.',
          style: TextStyle(color: RoseColors.textMuted, fontSize: 13.5),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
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

        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: GlassSurface(
            radius: 16,
            padding: const EdgeInsets.all(12),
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
                          color: RoseColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        act.argsSummary,
                        style: const TextStyle(
                          fontSize: 11.5,
                          color: RoseColors.textMuted,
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
                              if (act.beforeShot != null &&
                                  act.afterShot != null)
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 6),
                                  child: Icon(
                                    Icons.arrow_forward_rounded,
                                    size: 14,
                                    color: RoseColors.textMuted,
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
                                  color: RoseColors.cyan,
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
          ),
        );
      },
    );
  }

  void _showActionShotsDialog(ActionLogEntry act) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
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
                        color: RoseColors.textMuted,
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
                      style: TextStyle(fontSize: 11.5, color: RoseColors.mint),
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

  // -------------------------------------------------------------- composer
  Widget _composer(AgentController c) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
      child: GlassSurface(
        radius: 999,
        blur: true,
        padding: const EdgeInsets.fromLTRB(6, 5, 5, 5),
        child: Row(
          children: [
            // "+" opens the glass feature sheet.
            Material(
              color: Colors.transparent,
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _openFeatureSheet(c),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.10),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: const Icon(
                    Icons.add_rounded,
                    color: RoseColors.textPrimary,
                    size: 24,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _textController,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => _sendPrompt(),
                style: const TextStyle(
                  fontSize: 15,
                  color: RoseColors.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: c.offlineModeActive
                      ? 'Offline: "turn on the torch"'
                      : 'Ask Rose anything...',
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            if (c.isRunningTextTask)
              const SizedBox(
                width: 42,
                height: 42,
                child: Padding(
                  padding: EdgeInsets.all(10),
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
              )
            else ...[
              IconButton(
                tooltip: c.isSessionActive
                    ? (c.isMuted ? 'Unmute mic' : 'Mute mic')
                    : 'Speak to Rose',
                visualDensity: VisualDensity.compact,
                onPressed: () {
                  if (c.isSessionActive) {
                    c.toggleMute();
                  } else {
                    c.startSession();
                  }
                },
                icon: Icon(
                  c.isMuted ? Icons.mic_off_rounded : Icons.mic_none_rounded,
                  color: c.isSessionActive
                      ? RoseColors.mint
                      : RoseColors.textSecondary,
                  size: 24,
                ),
              ),
              // Gradient wave button: send when typing, voice mode otherwise.
              Material(
                color: Colors.transparent,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: _hasText
                      ? _sendPrompt
                      : () {
                          if (c.isSessionActive) {
                            c.stopSession();
                          } else {
                            c.startSession();
                          }
                        },
                  child: Container(
                    width: 46,
                    height: 46,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF67E8F9),
                          Color(0xFFA5B4FC),
                          Color(0xFFF9A8D4),
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: RoseColors.violet.withValues(alpha: 0.5),
                          blurRadius: 16,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Icon(
                      _hasText
                          ? Icons.arrow_upward_rounded
                          : c.isSessionActive
                          ? Icons.stop_rounded
                          : Icons.graphic_eq_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  /// Glass bottom sheet with every feature — home stays clean, nothing lost.
  void _openFeatureSheet(AgentController c) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return GlassBackground(
          child: SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(sheetContext).size.height * 0.86,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.3),
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 14, 20, 4),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        "Rose's features",
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: RoseColors.textPrimary,
                        ),
                      ),
                    ),
                  ),
                  Flexible(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
                      children: [
                        _quickChips(sheetContext),
                        const SizedBox(height: 16),
                        ..._featureCards(c, sheetContext),
                        const SizedBox(height: 11),
                        _FeatureCard(
                          icon: Icons.psychology_rounded,
                          gradient: const [
                            Color(0xFFA78BFA),
                            Color(0xFF38BDF8),
                          ],
                          title: 'Memory',
                          subtitle: 'View memories and scheduled jobs',
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            widget.onOpenMemory();
                          },
                        ),
                        const SizedBox(height: 11),
                        _FeatureCard(
                          icon: Icons.shield_rounded,
                          gradient: const [
                            Color(0xFF34D399),
                            Color(0xFF6366F1),
                          ],
                          title: 'Permissions',
                          subtitle: c.permissions.coreReady
                              ? 'All essential permissions are ON'
                              : 'Mic / Accessibility setup is pending',
                          badges: [
                            if (!c.permissions.coreReady)
                              const GlassBadge(
                                label: 'SETUP',
                                color: RoseColors.amber,
                              ),
                          ],
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            widget.onOpenPermissions();
                          },
                        ),
                        const SizedBox(height: 11),
                        _FeatureCard(
                          icon: Icons.settings_rounded,
                          gradient: const [
                            Color(0xFF94A3B8),
                            Color(0xFF6366F1),
                          ],
                          title: 'Settings',
                          subtitle: 'API key, model, safety mode and more',
                          badges: [
                            if (c.settings.apiKey.trim().isEmpty)
                              const GlassBadge(
                                label: 'API KEY',
                                color: RoseColors.amber,
                              ),
                          ],
                          onTap: () {
                            Navigator.of(sheetContext).pop();
                            widget.onOpenSettings();
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Round glass control button with label underneath (mic/speaker/camera...).
class _GlassRoundButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final bool danger;
  final VoidCallback? onPressed;

  const _GlassRoundButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onPressed,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final accent = danger ? const Color(0xFFEF4444) : RoseColors.violet;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: Semantics(
        button: true,
        label: label,
        child: Tooltip(
          message: label,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Material(
                color: Colors.transparent,
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onPressed,
                  child: Container(
                    width: 58,
                    height: 58,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: active
                          ? LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: danger
                                  ? const [Color(0xFFEF4444), Color(0xFF991B1B)]
                                  : const [
                                      RoseColors.violet,
                                      RoseColors.indigo,
                                    ],
                            )
                          : LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                Colors.white.withValues(alpha: 0.10),
                                Colors.white.withValues(alpha: 0.04),
                              ],
                            ),
                      border: Border.all(
                        color: active
                            ? Colors.white.withValues(alpha: 0.35)
                            : Colors.white.withValues(alpha: 0.12),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: active
                              ? accent.withValues(alpha: 0.45)
                              : Colors.black.withValues(alpha: 0.25),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Icon(icon, color: Colors.white, size: 24),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: active
                      ? RoseColors.textPrimary
                      : RoseColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Glass feature card: gradient icon tile, title + badges, subtitle, chevron.
class _FeatureCard extends StatelessWidget {
  final IconData icon;
  final List<Color> gradient;
  final String title;
  final String subtitle;
  final List<Widget> badges;
  final Color? accentBorder;
  final VoidCallback onTap;

  const _FeatureCard({
    required this.icon,
    required this.gradient,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.badges = const [],
    this.accentBorder,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onTap,
        child: GlassSurface(
          radius: 22,
          borderColor: accentBorder,
          padding: const EdgeInsets.all(15),
          child: Row(
            children: [
              GlassIconTile(icon: icon, gradient: gradient),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: RoseColors.textPrimary,
                          ),
                        ),
                        ...badges,
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        height: 1.35,
                        color: RoseColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              const Icon(
                Icons.chevron_right_rounded,
                color: RoseColors.textMuted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
