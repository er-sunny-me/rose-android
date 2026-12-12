import 'package:material_ui/material_ui.dart';

import '../../services/device_bridge.dart';
import '../../services/xyz_ide.dart';

/// Settings card: Xyz.IDE Coding connection status, one-time setup
/// (permission + allow-external-apps guide), ping test.
/// Skills apne alag SkillsCard me hain (Settings).
class XyzCodingCard extends StatefulWidget {
  const XyzCodingCard({super.key});

  @override
  State<XyzCodingCard> createState() => _XyzCodingCardState();
}

class _XyzCodingCardState extends State<XyzCodingCard> {
  final DeviceBridge _bridge = DeviceBridge();
  late final XyzIdeService _xyz = XyzIdeService(_bridge);

  Map<String, dynamic>? _status;
  String? _pingResult;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final st = await _xyz.status();
    if (!mounted) return;
    setState(() => _status = st);
  }

  Future<void> _requestPermission() async {
    setState(() => _busy = true);
    final st = await _bridge.xyzRequestPermission();
    if (!mounted) return;
    setState(() {
      _status = st;
      _busy = false;
    });
  }

  Future<void> _ping() async {
    setState(() {
      _busy = true;
      _pingResult = 'Ping chal raha hai...';
    });
    final res = await _xyz.ping();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _pingResult = res['ok'] == true
          ? 'Ping OK — Xyz.IDE Ubuntu se jawab aaya. Coding taiyaar hai.'
          : '${res['error'] ?? 'Ping fail'}'
              '${res['hint'] != null ? '\n\n${res['hint']}' : ''}';
    });
    _refresh();
  }

  Widget _statusRow(String label, bool? ok, String okText, String badText) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Icon(
            ok == null
                ? Icons.help_outline
                : ok
                    ? Icons.check_circle
                    : Icons.cancel,
            size: 18,
            color: ok == true
                ? const Color(0xFF34D399)
                : const Color(0xFFF87171),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$label: ${ok == true ? okText : badText}',
              style: const TextStyle(fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final installed = _status?['installed'] as bool?;
    final permission = _status?['permissionGranted'] as bool?;

    return Material(
      color: const Color(0xFF131A2B),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: Color(0xFF283548)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                Icon(Icons.code, size: 20, color: Color(0xFF38BDF8)),
                SizedBox(width: 8),
                Text(
                  'Xyz.IDE Coding',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ],
            ),
            const SizedBox(height: 6),
            const Text(
              'Rose phone par coding Xyz.IDE (Mobile Code) ke Ubuntu me '
              'karti hai — Claude Code, Antigravity, Codex, OpenCode, Kilo. '
              'Workspace: /root/projects',
              style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
            ),
            const SizedBox(height: 10),
            _statusRow('Xyz.IDE app', installed, 'installed hai',
                'installed nahi hai — pehle Mobile Code install karo'),
            _statusRow('Command permission', permission, 'mili hui hai',
                'nahi mili — neeche Permission do dabao'),
            const SizedBox(height: 8),
            const Text(
              'Ek baar ka setup (Xyz.IDE ke andar): terminal khol kar ye chalao, '
              'phir Xyz.IDE band karke dobara kholo:\n'
              'mkdir -p ~/.termux && echo "allow-external-apps=true" >> ~/.termux/termux.properties',
              style: TextStyle(
                fontSize: 11.5,
                color: Color(0xFF94A3B8),
                fontFamily: 'monospace',
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton.tonal(
                  onPressed: _busy || permission == true
                      ? null
                      : _requestPermission,
                  child: const Text('Permission do'),
                ),
                FilledButton(
                  onPressed: _busy ? null : _ping,
                  child: const Text('Test ping'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : _refresh,
                  child: const Text('Refresh'),
                ),
              ],
            ),
            if (_pingResult != null) ...[
              const SizedBox(height: 10),
              Text(
                _pingResult!,
                style: const TextStyle(fontSize: 12.5, height: 1.4),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
