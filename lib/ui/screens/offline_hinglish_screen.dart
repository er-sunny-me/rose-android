import 'package:material_ui/material_ui.dart';

import '../../state/agent_controller.dart';

/// Offline Hinglish mode (Update 3): airplane mode on, phir bhi Rose
/// chalti hai. Mic button uses the phone's built-in hi-IN recognizer
/// (prefer-offline); typed commands always work, pack ho ya na ho.
/// English example commands shown as chips. A chip's label is sent
/// as the command itself, so every entry is a phrasing the offline
/// parser already understands.
const List<String> _exampleCommands = [
  'Turn on the torch',
  'Set an alarm for 7 AM',
  'Set a timer for 5 minutes',
  'Open WhatsApp',
  'Battery status',
  "What's today's date?",
  'Morning brief',
  'Turn the volume up',
  'Set brightness to 60 percent',
  'Reminder in 10 minutes to drink water',
  'Call Rahul',
  'Video mode',
  'Run macro video mode',
  'Macro list',
  'Forget the office thing',
  'PC inbox',
  'Find my phone',
  'Open Settings',
];

class OfflineHinglishScreen extends StatefulWidget {
  final AgentController controller;

  const OfflineHinglishScreen({super.key, required this.controller});

  @override
  State<OfflineHinglishScreen> createState() => _OfflineHinglishScreenState();
}

class _OfflineHinglishScreenState extends State<OfflineHinglishScreen> {
  final TextEditingController _textController = TextEditingController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.controller.refreshConnectivity();
    });
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _sendTyped() {
    final txt = _textController.text.trim();
    if (txt.isEmpty) return;
    _textController.clear();
    widget.controller.runOfflineCommand(txt);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Offline Mode'),
        backgroundColor: const Color(0xFF0F1524),
        actions: [
          IconButton(
            tooltip: 'Refresh connectivity',
            onPressed: c.refreshConnectivity,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: AnimatedBuilder(
        animation: c,
        builder: (context, _) {
          final online = c.isOnline;
          final forced = c.settings.offlineForceMode;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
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
                    Row(
                      children: [
                        Icon(
                          c.offlineModeActive
                              ? Icons.airplanemode_active_rounded
                              : Icons.wifi_rounded,
                          color: c.offlineModeActive
                              ? const Color(0xFFFBBF24)
                              : const Color(0xFF34D399),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            c.offlineModeActive
                                ? 'Offline mode ON — no internet, but Rose '
                                      'still works'
                                : 'Online mode — internet available, '
                                      'Gemini Live will be used',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      forced
                          ? 'Force-offline is ON in Settings (demo mode). '
                                'Commands are parsed on-device, without '
                                'internet.'
                          : online == false
                          ? c.airplaneMode
                                ? 'Airplane mode detected. Commands will '
                                      'run on-device — no API calls.'
                                : 'No internet. Commands will run '
                                      'on-device — no API calls.'
                          : 'Offline mode turns on automatically when '
                                'the internet drops. For a demo, you can '
                                'also enable force-offline in Settings.',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFF94A3B8),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              Center(
                child: Column(
                  children: [
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: c.offlineListening
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF0284C7),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 26,
                          vertical: 16,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(28),
                        ),
                      ),
                      onPressed: c.offlineRunning
                          ? null
                          : c.offlineListening
                          ? c.stopOfflineListening
                          : c.listenOfflineCommand,
                      icon: Icon(
                        c.offlineListening
                            ? Icons.stop_rounded
                            : Icons.mic_rounded,
                        size: 22,
                      ),
                      label: Text(
                        c.offlineListening
                            ? 'Listening... tap to stop'
                            : 'Speak a command',
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Voice needs the Hindi offline voice pack. Without it, '
                      'type below — typing always works offline.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Color(0xFF64748B),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _textController,
                      textInputAction: TextInputAction.send,
                      onSubmitted: (_) => _sendTyped(),
                      decoration: InputDecoration(
                        hintText: 'Type: "Turn on the torch"',
                        isDense: true,
                        filled: true,
                        fillColor: const Color(0xFF131A2B),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(24),
                          borderSide: const BorderSide(
                            color: Color(0xFF334155),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  c.offlineRunning
                      ? const SizedBox(
                          width: 40,
                          height: 40,
                          child: Padding(
                            padding: EdgeInsets.all(8),
                            child: CircularProgressIndicator(strokeWidth: 2.5),
                          ),
                        )
                      : IconButton.filled(
                          onPressed: _sendTyped,
                          icon: const Icon(Icons.send_rounded),
                        ),
                ],
              ),
              const SizedBox(height: 16),
              const Text(
                'Try one',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final example in _exampleCommands)
                    ActionChip(
                      label: Text(
                        example,
                        style: const TextStyle(fontSize: 12),
                      ),
                      onPressed: c.offlineRunning
                          ? null
                          : () => c.runOfflineCommand(example),
                    ),
                ],
              ),
              if (c.lastOfflineCommand != null) ...[
                const SizedBox(height: 18),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131A2B),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFF283548)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'You: ${c.lastOfflineCommand}',
                        style: const TextStyle(
                          fontSize: 13,
                          color: Color(0xFFCBD5E1),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Rose: ${c.lastOfflineResponse ?? '...'}',
                        style: const TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (c.settings.offlineTtsEnabled)
                        Align(
                          alignment: Alignment.centerRight,
                          child: TextButton.icon(
                            onPressed: c.stopOfflineSpeaking,
                            icon: const Icon(
                              Icons.volume_off_rounded,
                              size: 16,
                            ),
                            label: const Text('Stop speaking'),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              const Text(
                'Safety works the same offline: a confirmation card '
                'appears before calls, and Rose will not perform '
                'banking/UPI steps.',
                style: TextStyle(fontSize: 12, color: Color(0xFF64748B)),
              ),
            ],
          );
        },
      ),
    );
  }
}
