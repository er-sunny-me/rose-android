import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/handoff.dart';
import '../../state/agent_controller.dart';

/// Phone ↔ PC handoff (Update 7): "Phone par copy, PC par paste —
/// aur PC se phone bajao."
///
/// Server OFF by default, LAN-only, token auth, auto-off. PC side
/// needs no install: browser page at the shown URL, or
/// tools/rose_handoff.py.
class HandoffScreen extends StatefulWidget {
  final AgentController controller;
  const HandoffScreen({super.key, required this.controller});

  @override
  State<HandoffScreen> createState() => _HandoffScreenState();
}

class _HandoffScreenState extends State<HandoffScreen> {
  AgentController get c => widget.controller;
  bool _tokenRevealed = false;
  bool _busy = false;
  final TextEditingController _sendCtrl = TextEditingController();

  @override
  void dispose() {
    _sendCtrl.dispose();
    super.dispose();
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack('$label copy ho gaya.');
  }

  Future<void> _toggleServer(bool on) async {
    setState(() => _busy = true);
    final message = on
        ? await c.startHandoffServer()
        : await () async {
            await c.stopHandoffServer();
            return 'Handoff band ho gaya.';
          }();
    if (mounted) setState(() => _busy = false);
    _snack(message);
  }

  Future<void> _openInboxItem(HandoffInboxItem item) async {
    if (!item.isLink) {
      await _copy(item.text, 'Text');
      return;
    }
    final uri = Uri.tryParse(item.text.trim());
    final host = uri?.host ?? '';
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Link kholun?'),
        content: Text(
          'PC se aaya link:\n${item.text}\n\n'
          'Domain: ${host.isEmpty ? 'samajh nahi aaya' : host}\n'
          'Sirf tab kholo jab ye tumhara bheja hua ho.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nahi'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Khol do'),
          ),
        ],
      ),
    );
    if (go == true) {
      final ok = await c.openHandoffLink(item.text.trim());
      _snack(ok ? 'Link khol diya.' : 'Link nahi khula.');
    }
  }

  String _sizeLabel(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _timeLabel(DateTime t) {
    final now = DateTime.now();
    final hh = t.hour.toString().padLeft(2, '0');
    final mm = t.minute.toString().padLeft(2, '0');
    final sameDay =
        t.year == now.year && t.month == now.month && t.day == now.day;
    return sameDay ? '$hh:$mm' : '${t.day}/${t.month} $hh:$mm';
  }

  Widget _section(String title, List<Widget> children) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final running = c.handoffRunning;
        return Scaffold(
          appBar: AppBar(title: const Text('Phone ↔ PC')),
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _section('Handoff server', [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(running ? 'ON hai' : 'OFF hai'),
                  subtitle: Text(
                    running
                        ? 'PC browser me kholo: ${c.handoffUrl}'
                        : 'ON karne par PC isi Wi-Fi se clipboard, file, '
                              'link bhej sakega aur phone baja sakega.',
                  ),
                  value: running,
                  onChanged: _busy ? null : _toggleServer,
                ),
                if (running && c.handoffAutoOffAt != null)
                  Text(
                    'Auto-off: ${_timeLabel(c.handoffAutoOffAt!)} '
                    '(${c.handoffAutoOffMinutes} minute)',
                    style: const TextStyle(fontSize: 12),
                  ),
                const SizedBox(height: 6),
                const Text(
                  '⚠️ Ye plain HTTP hai (LAN ke andar). Sirf apne ghar ke '
                  'Wi-Fi par ON rakho, token kisi ko mat do, kaam ho '
                  'jaye to OFF kar do.',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFFFBBF24)),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        c.handoffUrl,
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      tooltip: 'URL copy karo',
                      onPressed: () => _copy(c.handoffUrl, 'URL'),
                    ),
                  ],
                ),
                Row(
                  children: [
                    Expanded(
                      child: SelectableText(
                        _tokenRevealed
                            ? (c.handoffTokenForReveal.isEmpty
                                  ? '(server ON karne par token banega)'
                                  : c.handoffTokenForReveal)
                            : 'Token: ••••••••',
                        style: const TextStyle(fontSize: 13),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        _tokenRevealed
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                        size: 18,
                      ),
                      tooltip: _tokenRevealed ? 'Chhupao' : 'Dikhao',
                      onPressed: () async {
                        await c.ensureHandoffToken();
                        setState(() => _tokenRevealed = !_tokenRevealed);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      tooltip: 'Token copy karo',
                      onPressed: () async {
                        final token = await c.ensureHandoffToken();
                        await _copy(token, 'Token');
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      tooltip: 'Naya token banao',
                      onPressed: () async {
                        await c.regenerateHandoffToken();
                        _snack('Naya token ban gaya — purana band.');
                      },
                    ),
                  ],
                ),
                const Text(
                  'PC par: browser me upar wala URL kholo → token paste '
                  'karo → clipboard/file/ring sab wahi se. Ya script: '
                  'tools/rose_handoff.py',
                  style: TextStyle(fontSize: 12.5),
                ),
              ]),
              _section('Permissions (phone par control tumhara)', [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Clipboard trusted'),
                  subtitle: const Text(
                    'ON ho to PC bina puche clipboard le sakta hai. '
                    'OTP/password jaisa clipboard phir bhi puchega.',
                  ),
                  value: c.handoffClipboardTrusted,
                  onChanged: (v) => c.setHandoffOptions(clipboardTrusted: v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Find-my-phone ring allowed'),
                  subtitle: const Text(
                    'PC token ke saath phone zor se baja sakta hai '
                    '(30 sec, silent/DND me bhi). Gum phone ke liye hai.',
                  ),
                  value: c.handoffRingAllowed,
                  onChanged: (v) => c.setHandoffOptions(ringAllowed: v),
                ),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.photo_camera_rounded),
                  title: Text('Camera photo: hamesha confirm'),
                  subtitle: Text(
                    'PC photo maange to phone par confirm card aayega — '
                    'Full Access me bhi. Chupke se photo kabhi nahi.',
                  ),
                ),
                if (c.handoffRinging)
                  FilledButton.icon(
                    onPressed: () async {
                      await c.stopHandoffRing();
                      _snack('Bajna band kar diya.');
                    },
                    icon: const Icon(Icons.notifications_off_rounded),
                    label: const Text('Bajna band karo'),
                  ),
              ]),
              _section('PC par bhejo (continue-on-PC)', [
                TextField(
                  controller: _sendCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Link ya note',
                    hintText: 'https://… ya kuch bhi likho',
                  ),
                  minLines: 1,
                  maxLines: 3,
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: () async {
                        final message = await c.sendTextToPc(_sendCtrl.text);
                        _sendCtrl.clear();
                        _snack(message);
                      },
                      icon: const Icon(Icons.send_rounded, size: 16),
                      label: const Text('PC par bhejo'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final message = await c.pickAndOfferHandoffFile();
                        _snack(message);
                      },
                      icon: const Icon(Icons.attach_file_rounded, size: 16),
                      label: const Text('File chuno PC ke liye'),
                    ),
                  ],
                ),
                const Text(
                  'Voice se bhi: "PC par bhej do …" bolo. Chuni hui '
                  'file 30 minute tak PC download kar sakta hai.',
                  style: TextStyle(fontSize: 12.5),
                ),
                if (c.handoffOfferedFiles.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  for (final f in c.handoffOfferedFiles)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: const Icon(Icons.upload_file_rounded),
                      title: Text(f.name),
                      subtitle: Text(
                        '${_sizeLabel(f.sizeBytes)} • PC ke liye ready',
                      ),
                    ),
                ],
                if (c.handoffPcInbox.isNotEmpty) ...[
                  const Divider(),
                  const Text(
                    'PC ke inbox me pada hai:',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                  for (final item in c.handoffPcInbox.take(5))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(
                        item.isLink ? Icons.link_rounded : Icons.notes_rounded,
                      ),
                      title: Text(
                        item.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(_timeLabel(item.time)),
                    ),
                ],
              ]),
              _section(
                'PC se aaya hai'
                '${c.handoffUnreadCount > 0 ? ' (${c.handoffUnreadCount} naya)' : ''}',
                [
                  if (c.handoffPhoneInbox.isEmpty)
                    const Text(
                      'Abhi kuch nahi aaya. PC page se link/note bhejo.',
                    ),
                  for (final item in c.handoffPhoneInbox.take(10))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading: Icon(
                        item.isLink ? Icons.link_rounded : Icons.notes_rounded,
                        color: item.read ? null : const Color(0xFF34D399),
                      ),
                      title: Text(
                        item.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(_timeLabel(item.time)),
                      trailing: const Icon(Icons.open_in_new_rounded, size: 16),
                      onTap: () => _openInboxItem(item),
                    ),
                  if (c.handoffPhoneInbox.isNotEmpty)
                    Row(
                      children: [
                        TextButton(
                          onPressed: c.markHandoffInboxRead,
                          child: const Text('Sab padha hua mark karo'),
                        ),
                        TextButton(
                          onPressed: c.clearHandoffInbox,
                          child: const Text('Inbox saaf karo'),
                        ),
                      ],
                    ),
                ],
              ),
              _section('PC se aayi files', [
                if (c.handoffReceivedFiles.isEmpty)
                  const Text(
                    'Koi file nahi aayi. PC page par drag-drop karo — '
                    'file yahan aayegi, apne aap nahi khulegi.',
                  ),
                for (final f in c.handoffReceivedFiles.take(10))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: const Icon(Icons.insert_drive_file_rounded),
                    title: Text(f.name),
                    subtitle: Text(
                      '${_sizeLabel(f.sizeBytes)} • ${_timeLabel(f.time)}',
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: () async {
                        final message = await c.openReceivedHandoffFile(f);
                        _snack(message);
                      },
                      child: const Text('Kholo'),
                    ),
                  ),
              ]),
              _section('Log', [
                if (c.handoffLog.isEmpty)
                  const Text('Abhi koi transfer nahi hua.'),
                for (final entry in c.handoffLog.take(15))
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: Icon(
                      entry.allowed
                          ? Icons.check_circle_rounded
                          : Icons.block_rounded,
                      size: 16,
                      color: entry.allowed
                          ? const Color(0xFF34D399)
                          : const Color(0xFFF87171),
                    ),
                    title: Text(
                      '${entry.action} — ${entry.ip}',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                    subtitle: Text(
                      '${_timeLabel(entry.time)}'
                      '${entry.note.isEmpty ? '' : ' • ${entry.note}'}',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
              ]),
            ],
          ),
        );
      },
    );
  }
}
