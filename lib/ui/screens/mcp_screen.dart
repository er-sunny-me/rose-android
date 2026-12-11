import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/mcp.dart';
import '../../state/agent_controller.dart';

/// MCP (Update 5): "PC wala AI mere phone ko control kar raha hai."
///
/// Two directions:
/// - Rose uses external tools (external MCP servers, confirm-first)
/// - Control Rose from your PC (LAN MCP server, OFF by default, token +
///   on-phone confirm card, auto-off)
class McpScreen extends StatefulWidget {
  final AgentController controller;
  const McpScreen({super.key, required this.controller});

  @override
  State<McpScreen> createState() => _McpScreenState();
}

class _McpScreenState extends State<McpScreen> {
  AgentController get c => widget.controller;
  bool _tokenRevealed = false;
  bool _busy = false;

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _copy(String text, String label) async {
    await Clipboard.setData(ClipboardData(text: text));
    _snack('$label copied.');
  }

  Future<void> _addOrEditServer([McpServerConfig? existing]) async {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final urlCtrl = TextEditingController(text: existing?.url ?? '');
    final tokenCtrl = TextEditingController(text: existing?.token ?? '');
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'Add MCP server' : 'Edit MCP server'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Name (e.g. My PC)',
                ),
              ),
              TextField(
                controller: urlCtrl,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(
                  labelText: 'URL',
                  hintText: 'http://192.168.1.10:8765/mcp',
                  helperText: 'HTTP only on your home LAN; use HTTPS for anything outside.',
                ),
              ),
              TextField(
                controller: tokenCtrl,
                obscureText: true,
                decoration: const InputDecoration(
                  labelText: 'Bearer token (if the server requires one)',
                  helperText: 'The token stays in the phone\'s secure store.',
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
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (saved != true) return;
    final name = nameCtrl.text.trim();
    final url = urlCtrl.text.trim();
    if (name.isEmpty || url.isEmpty) {
      _snack('Both name and URL are required.');
      return;
    }
    final config =
        (existing ??
                McpServerConfig(id: c.newMcpServerId(), name: name, url: url))
            .copyWith(name: name, url: url, token: tokenCtrl.text.trim());
    await c.saveMcpServer(config);
    _snack('Server saved — now tap "Test".');
  }

  Future<void> _runTool(McpServerConfig config, McpRemoteTool tool) async {
    final argsCtrl = TextEditingController(text: '{}');
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${config.name} → ${tool.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (tool.description.isNotEmpty) Text(tool.description),
            const SizedBox(height: 8),
            TextField(
              controller: argsCtrl,
              maxLines: 4,
              decoration: const InputDecoration(
                labelText: 'Arguments (JSON)',
                hintText: '{"query": "hello"}',
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'If it is not trusted, a confirm card appears first.',
              style: TextStyle(fontSize: 12),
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
            child: const Text('Run tool'),
          ),
        ],
      ),
    );
    if (go != true || !mounted) return;
    Map<String, dynamic> args;
    try {
      final decoded = jsonDecode(
        argsCtrl.text.trim().isEmpty ? '{}' : argsCtrl.text,
      );
      if (decoded is! Map) throw const FormatException('object chahiye');
      args = Map<String, dynamic>.from(decoded);
    } catch (_) {
      _snack('Arguments are not a valid JSON object.');
      return;
    }
    setState(() => _busy = true);
    final result = await c.callExternalMcpToolManual(config, tool.name, args);
    if (!mounted) return;
    setState(() => _busy = false);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('${tool.name} result'),
        content: SingleChildScrollView(child: SelectableText(result)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String text, IconData icon, Color color) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 18, 4, 8),
    child: Row(
      children: [
        Icon(icon, color: color, size: 20),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );

  Widget _card(Widget child) => Material(
    color: const Color(0xFF131A2B),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: const BorderSide(color: Color(0xFF283548)),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(padding: const EdgeInsets.all(14), child: child),
  );

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final running = c.mcpServerRunning;
        return Scaffold(
          appBar: AppBar(title: const Text('MCP — PC ↔ Rose')),
          body: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const Text(
                'With MCP, Rose can use external tools, and an AI on your PC '
                'can ask Rose to do things on your phone — with a safety '
                'confirmation in both directions.',
                style: TextStyle(fontSize: 13),
              ),

              _sectionTitle(
                'Rose uses external tools',
                Icons.output_rounded,
                const Color(0xFF38BDF8),
              ),
              if (c.mcpServers.isEmpty)
                _card(
                  const Text(
                    'No MCP servers yet. Run an MCP server on your PC or a server, '
                    'then add its URL here. Rose can run tools by voice too — '
                    'after a confirm card.',
                  ),
                ),
              for (final config in c.mcpServers) ...[
                _card(
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              config.name,
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          Switch(
                            value: config.enabled,
                            onChanged: (v) =>
                                c.saveMcpServer(config.copyWith(enabled: v)),
                          ),
                        ],
                      ),
                      Text(
                        config.url,
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF94A3B8),
                        ),
                      ),
                      if (c.mcpServerStatus[config.id] != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          c.mcpServerStatus[config.id]!,
                          style: const TextStyle(fontSize: 12.5),
                        ),
                      ],
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        children: [
                          FilledButton.tonalIcon(
                            onPressed: _busy
                                ? null
                                : () async {
                                    setState(() => _busy = true);
                                    final status = await c.testMcpServer(
                                      config,
                                    );
                                    if (mounted) {
                                      setState(() => _busy = false);
                                      _snack(status);
                                    }
                                  },
                            icon: const Icon(Icons.wifi_tethering_rounded),
                            label: const Text('Test'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _addOrEditServer(config),
                            icon: const Icon(Icons.edit_rounded),
                            label: const Text('Edit'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () async {
                              await c.deleteMcpServer(config.id);
                              _snack('"${config.name}" removed.');
                            },
                            icon: const Icon(Icons.delete_outline_rounded),
                            label: const Text('Delete'),
                          ),
                        ],
                      ),
                      if ((c.mcpToolsCache[config.id] ?? []).isNotEmpty) ...[
                        const Divider(height: 24),
                        const Text(
                          'Tools (trusted = runs without a confirm card)',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        for (final tool in c.mcpToolsCache[config.id]!)
                          ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(tool.name),
                            subtitle: Text(
                              tool.description.isEmpty
                                  ? 'No description'
                                  : tool.description,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip:
                                      config.disabledTools.contains(tool.name)
                                      ? 'Enable tool'
                                      : 'Disable tool',
                                  icon: Icon(
                                    config.disabledTools.contains(tool.name)
                                        ? Icons.block_rounded
                                        : Icons.check_circle_outline_rounded,
                                    color:
                                        config.disabledTools.contains(tool.name)
                                        ? const Color(0xFFF87171)
                                        : const Color(0xFF34D399),
                                  ),
                                  onPressed: () => c.setMcpToolDisabled(
                                    config.id,
                                    tool.name,
                                    !config.disabledTools.contains(tool.name),
                                  ),
                                ),
                                Switch(
                                  value: config.trustedTools.contains(
                                    tool.name,
                                  ),
                                  onChanged:
                                      config.disabledTools.contains(tool.name)
                                      ? null
                                      : (v) => c.setMcpToolTrusted(
                                          config.id,
                                          tool.name,
                                          v,
                                        ),
                                ),
                                IconButton(
                                  tooltip: 'Run tool',
                                  icon: const Icon(Icons.play_arrow_rounded),
                                  onPressed:
                                      _busy ||
                                          config.disabledTools.contains(
                                            tool.name,
                                          )
                                      ? null
                                      : () => _runTool(config, tool),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ],
              FilledButton.icon(
                onPressed: () => _addOrEditServer(),
                icon: const Icon(Icons.add_rounded),
                label: const Text('Add MCP server'),
              ),

              _sectionTitle(
                'Control Rose from your PC',
                Icons.phone_android_rounded,
                const Color(0xFFA78BFA),
              ),
              _card(
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            running
                                ? 'Server is on'
                                : 'Server is off (default)',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Switch(
                          value: running,
                          onChanged: _busy
                              ? null
                              : (v) async {
                                  setState(() => _busy = true);
                                  if (v) {
                                    final msg = await c.startMcpServer();
                                    _snack(msg);
                                  } else {
                                    await c.stopMcpServer();
                                    _snack('MCP server turned off.');
                                  }
                                  if (mounted) {
                                    setState(() => _busy = false);
                                  }
                                },
                        ),
                      ],
                    ),
                    const Text(
                      'Only from your home Wi-Fi (LAN), with a token. Brief, '
                      'battery and macros are available directly; running a macro, '
                      'speaking, or opening an app needs a confirm card on the phone. '
                      'There are no shell/tap/type/payment tools at all.',
                      style: TextStyle(fontSize: 12.5),
                    ),
                    const SizedBox(height: 10),
                    SelectableText(
                      'Address: ${c.mcpServerUrl}',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (running && c.mcpServerAutoOffAt != null)
                      Text(
                        'Auto-off: ${c.mcpServerAutoOffAt!.hour.toString().padLeft(2, '0')}:${c.mcpServerAutoOffAt!.minute.toString().padLeft(2, '0')}',
                        style: const TextStyle(fontSize: 12.5),
                      ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: SelectableText(
                            _tokenRevealed &&
                                    c.mcpServerTokenForReveal.isNotEmpty
                                ? 'Token: ${c.mcpServerTokenForReveal}'
                                : 'Token: •••••••• (hidden)',
                            style: const TextStyle(fontSize: 12.5),
                          ),
                        ),
                        IconButton(
                          tooltip: _tokenRevealed ? 'Hide' : 'Show',
                          icon: Icon(
                            _tokenRevealed
                                ? Icons.visibility_off_rounded
                                : Icons.visibility_rounded,
                          ),
                          onPressed: () async {
                            await c.ensureMcpServerToken();
                            setState(() => _tokenRevealed = !_tokenRevealed);
                          },
                        ),
                        IconButton(
                          tooltip: 'Copy token',
                          icon: const Icon(Icons.copy_rounded),
                          onPressed: () async {
                            final token = await c.ensureMcpServerToken();
                            await _copy(token, 'Token');
                          },
                        ),
                        IconButton(
                          tooltip: 'Generate new token',
                          icon: const Icon(Icons.refresh_rounded),
                          onPressed: () async {
                            await c.regenerateMcpServerToken();
                            _snack(
                              'New token created — the old one will no longer work.',
                            );
                          },
                        ),
                      ],
                    ),
                    const Divider(height: 24),
                    Wrap(
                      spacing: 16,
                      runSpacing: 8,
                      children: [
                        DropdownButton<int>(
                          value: c.mcpAutoOffMinutes,
                          items: const [5, 15, 30, 60, 120]
                              .map(
                                (m) => DropdownMenuItem(
                                  value: m,
                                  child: Text('Auto-off: $m min'),
                                ),
                              )
                              .toList(),
                          onChanged: running
                              ? null
                              : (v) {
                                  if (v != null) {
                                    c.setMcpServerOptions(autoOffMinutes: v);
                                  }
                                },
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text('Speak trusted'),
                            Switch(
                              value: c.mcpSpeakTrusted,
                              onChanged: (v) =>
                                  c.setMcpServerOptions(speakTrusted: v),
                            ),
                          ],
                        ),
                      ],
                    ),
                    const Text(
                      'When Speak trusted is on, your PC can make Rose speak '
                      'without a confirm card. Other actions always need a card.',
                      style: TextStyle(fontSize: 12),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () async {
                            final token = await c.ensureMcpServerToken();
                            await _copy(
                              mcpCurlExample(c.mcpServerUrl, token),
                              'curl example',
                            );
                          },
                          icon: const Icon(Icons.terminal_rounded),
                          label: const Text('Copy curl example'),
                        ),
                        OutlinedButton.icon(
                          onPressed: () async {
                            final token = await c.ensureMcpServerToken();
                            await _copy(
                              mcpDesktopConfigJson(c.mcpServerUrl, token),
                              'Desktop config',
                            );
                          },
                          icon: const Icon(Icons.settings_applications_rounded),
                          label: const Text('Copy desktop config'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      '⚠️ Plain HTTP on the LAN — the token can be sniffed on '
                      'the same Wi-Fi. Only turn it on on a trusted home Wi-Fi, '
                      'turn it off when you are done, and keep the app open '
                      '(Android may stop the server in the background).'
                      '',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFFFBBF24),
                      ),
                    ),
                  ],
                ),
              ),

              _sectionTitle(
                'Connection log',
                Icons.receipt_long_rounded,
                const Color(0xFF94A3B8),
              ),
              _card(
                c.mcpLog.isEmpty
                    ? const Text(
                        'No PC requests yet. Turn the server on and run curl '
                        'from your PC — it will show up here.',
                      )
                    : Column(
                        children: [
                          for (final entry in c.mcpLog.take(20))
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              dense: true,
                              leading: Icon(
                                entry.allowed
                                    ? Icons.check_circle_rounded
                                    : Icons.cancel_rounded,
                                color: entry.allowed
                                    ? const Color(0xFF34D399)
                                    : const Color(0xFFF87171),
                                size: 18,
                              ),
                              title: Text(
                                '${entry.tool} — ${entry.ip}',
                                style: const TextStyle(fontSize: 13),
                              ),
                              subtitle: Text(
                                '${entry.time.hour.toString().padLeft(2, '0')}:${entry.time.minute.toString().padLeft(2, '0')}:${entry.time.second.toString().padLeft(2, '0')}'
                                '${entry.note.isEmpty ? '' : ' • ${entry.note}'}',
                                style: const TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),
              ),
            ],
          ),
        );
      },
    );
  }
}
