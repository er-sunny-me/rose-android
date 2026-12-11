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
    _snack('$label copied.');
  }

  Future<void> _toggleServer(bool on) async {
    setState(() => _busy = true);
    final message = on
        ? await c.startHandoffServer()
        : await () async {
            await c.stopHandoffServer();
            return 'Handoff turned off.';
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
        title: const Text('Open link?'),
        content: Text(
          'Link from your PC:\n${item.text}\n\n'
          'Domain: ${host.isEmpty ? 'unknown' : host}\n'
          'Only open it if you sent it yourself.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('No'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Open'),
          ),
        ],
      ),
    );
    if (go == true) {
      final ok = await c.openHandoffLink(item.text.trim());
      _snack(ok ? 'Link opened.' : 'Could not open the link.');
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
                  title: Text(running ? 'On' : 'Off'),
                  subtitle: Text(
                    running
                        ? 'Open in your PC browser: ${c.handoffUrl}'
                        : 'When on, your PC on this Wi-Fi can send clipboard, files, and '
                              'links, and ring your phone.',
                  ),
                  value: running,
                  onChanged: _busy ? null : _toggleServer,
                ),
                if (running && c.handoffAutoOffAt != null)
                  Text(
                    'Auto-off: ${_timeLabel(c.handoffAutoOffAt!)} '
                    '(${c.handoffAutoOffMinutes} minutes)',
                    style: const TextStyle(fontSize: 12),
                  ),
                const SizedBox(height: 6),
                const Text(
                  '⚠️ This is plain HTTP (inside your LAN). Only keep it on '
                  'your home Wi-Fi, never share the token, and turn it off '
                  'when you are done.',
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
                      tooltip: 'Copy URL',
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
                                  ? '(a token is created when the server is turned on)'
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
                      tooltip: _tokenRevealed ? 'Hide' : 'Show',
                      onPressed: () async {
                        await c.ensureHandoffToken();
                        setState(() => _tokenRevealed = !_tokenRevealed);
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      tooltip: 'Copy token',
                      onPressed: () async {
                        final token = await c.ensureHandoffToken();
                        await _copy(token, 'Token');
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      tooltip: 'Generate new token',
                      onPressed: () async {
                        await c.regenerateHandoffToken();
                        _snack(
                          'New token created — the old one no longer works.',
                        );
                      },
                    ),
                  ],
                ),
                const Text(
                  'On your PC: open the URL above in a browser → paste the token '
                  '→ clipboard/files/ring all work from there. Or use the script: '
                  'tools/rose_handoff.py',
                  style: TextStyle(fontSize: 12.5),
                ),
              ]),
              _section('Permissions (you stay in control on the phone)', [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Clipboard trusted'),
                  subtitle: const Text(
                    'When on, your PC can read the clipboard without asking. '
                    'Clipboard content that looks like an OTP/password still asks first.',
                  ),
                  value: c.handoffClipboardTrusted,
                  onChanged: (v) => c.setHandoffOptions(clipboardTrusted: v),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Find-my-phone ring allowed'),
                  subtitle: const Text(
                    'With the token, your PC can ring your phone loudly '
                    '(30 sec, even in silent/DND). For finding a lost phone.',
                  ),
                  value: c.handoffRingAllowed,
                  onChanged: (v) => c.setHandoffOptions(ringAllowed: v),
                ),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.photo_camera_rounded),
                  title: Text('Camera photo: always confirm'),
                  subtitle: Text(
                    'If your PC requests a photo, a confirm card appears on the phone — '
                    'even in Full Access. Never a photo in secret.',
                  ),
                ),
                if (c.handoffRinging)
                  FilledButton.icon(
                    onPressed: () async {
                      await c.stopHandoffRing();
                      _snack('Ringing stopped.');
                    },
                    icon: const Icon(Icons.notifications_off_rounded),
                    label: const Text('Stop ringing'),
                  ),
              ]),
              _section('Send to PC (continue on PC)', [
                TextField(
                  controller: _sendCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Link or note',
                    hintText: 'https://… or write anything',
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
                      label: const Text('Send to PC'),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton.icon(
                      onPressed: () async {
                        final message = await c.pickAndOfferHandoffFile();
                        _snack(message);
                      },
                      icon: const Icon(Icons.attach_file_rounded, size: 16),
                      label: const Text('Choose a file for your PC'),
                    ),
                  ],
                ),
                const Text(
                  'By voice too: say "send this to my PC …". The chosen '
                  'file can be downloaded by your PC for 30 minutes.',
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
                        '${_sizeLabel(f.sizeBytes)} • Ready for your PC',
                      ),
                    ),
                ],
                if (c.handoffPcInbox.isNotEmpty) ...[
                  const Divider(),
                  const Text(
                    'Waiting in your PC inbox:',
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
                'Received from your PC'
                '${c.handoffUnreadCount > 0 ? ' (${c.handoffUnreadCount} new)' : ''}',
                [
                  if (c.handoffPhoneInbox.isEmpty)
                    const Text(
                      'Nothing received yet. Send a link/note from the PC page.',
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
                          child: const Text('Mark all as read'),
                        ),
                        TextButton(
                          onPressed: c.clearHandoffInbox,
                          child: const Text('Clear inbox'),
                        ),
                      ],
                    ),
                ],
              ),
              _section('Files from your PC', [
                if (c.handoffReceivedFiles.isEmpty)
                  const Text(
                    'No files received yet. Drag and drop on the PC page — '
                    'the file will arrive here and will not open automatically.',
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
                      child: const Text('Open'),
                    ),
                  ),
              ]),
              _section('Log', [
                if (c.handoffLog.isEmpty) const Text('No transfers yet.'),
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
