import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../services/credential_locker.dart';
import '../../state/agent_controller.dart';

/// Credential Locker (Update 9) — password vault Rose can USE but
/// never SEE. Secrets stay in the native vault; this screen handles
/// metadata, and a password is revealed only here, after biometric
/// re-auth, auto-hidden. FLAG_SECURE while the screen is open.
class CredentialLockerScreen extends StatefulWidget {
  final AgentController controller;

  const CredentialLockerScreen({super.key, required this.controller});

  @override
  State<CredentialLockerScreen> createState() => _CredentialLockerScreenState();
}

class _CredentialLockerScreenState extends State<CredentialLockerScreen>
    with WidgetsBindingObserver {
  bool _loading = true;
  bool _exists = false;
  bool _unlocked = false;
  bool _biometricEnabled = false;
  int _autoLockMinutes = 2;
  List<CredentialMeta> _entries = const [];
  String _query = '';
  final TextEditingController _searchCtrl = TextEditingController();

  AgentController get c => widget.controller;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(c.setSecureScreenUi(true));
    _reload();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(c.setSecureScreenUi(false));
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Screen-off is handled natively; backgrounding the locker screen
    // locks the session too. (Agent fill still works within the
    // auto-lock window after unlocking and switching to the target app
    // without opening this screen.)
    if (state == AppLifecycleState.paused && _unlocked) {
      unawaited(c.vaultLockUi());
      if (mounted) setState(() => _unlocked = false);
    }
  }

  Future<void> _reload() async {
    final status = await c.vaultStatusUi();
    final unlocked = status['unlocked'] == true;
    final entries = unlocked ? await c.vaultEntriesUi() : <CredentialMeta>[];
    if (!mounted) return;
    setState(() {
      _exists = status['exists'] == true;
      _unlocked = unlocked;
      _biometricEnabled = status['biometricEnabled'] == true;
      _autoLockMinutes = (status['autoLockMinutes'] as num?)?.toInt() ?? 2;
      _entries = entries;
      _loading = false;
    });
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(msg)));
  }

  List<CredentialMeta> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return _entries
        .where(
          (e) =>
              e.title.toLowerCase().contains(q) ||
              e.packages.any((p) => p.contains(q)) ||
              e.domains.any((d) => d.contains(q)),
        )
        .toList();
  }

  // ------------------------------------------------------------ dialogs

  Future<String?> _passwordDialog({
    required String title,
    required String hint,
    String action = 'OK',
  }) async {
    final ctrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(
            labelText: hint,
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: Text(action),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return result;
  }

  Future<void> _createVault() async {
    final master = await _passwordDialog(
      title: 'Master password banao',
      hint: 'Master password (8+ characters)',
      action: 'Vault banao',
    );
    if (master == null || master.isEmpty) return;
    if (!mounted) return;
    final again = await _passwordDialog(
      title: 'Phir se wahi password',
      hint: 'Confirm master password',
      action: 'Confirm',
    );
    if (again != master) {
      _snack('Dono password match nahi hue');
      return;
    }
    final res = await c.vaultCreateUi(master);
    _snack(
      res['ok'] == true
          ? 'Vault ban gaya. Master password bhool gaye to recovery nahi hai!'
          : res['error']?.toString() ?? 'Vault nahi bana',
    );
    await _reload();
  }

  Future<void> _unlockMaster() async {
    final master = await _passwordDialog(
      title: 'Vault unlock karo',
      hint: 'Master password',
      action: 'Unlock',
    );
    if (master == null || master.isEmpty) return;
    final res = await c.vaultUnlockMasterUi(master);
    if (res['ok'] != true) {
      _snack(res['error']?.toString() ?? 'Unlock nahi hua');
    }
    await _reload();
  }

  Future<void> _unlockBiometric() async {
    final res = await c.vaultUnlockBiometricUi();
    if (res['ok'] != true) {
      _snack(res['error']?.toString() ?? 'Biometric se nahi khula');
    }
    await _reload();
  }

  Future<void> _editEntry([CredentialMeta? existing]) async {
    final titleCtrl = TextEditingController(text: existing?.title ?? '');
    final userCtrl = TextEditingController(text: existing?.username ?? '');
    final passCtrl = TextEditingController();
    final totpCtrl = TextEditingController();
    final packagesCtrl = TextEditingController(
      text: existing?.packages.join(', ') ?? '',
    );
    final domainsCtrl = TextEditingController(
      text: existing?.domains.join(', ') ?? '',
    );
    final notesCtrl = TextEditingController(text: existing?.notes ?? '');
    var trusted = existing?.trusted ?? false;
    var showPassword = false;
    var strength = 0;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: Text(
            existing == null ? 'Login add karo' : '"${existing.title}" badlo',
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Title (YouTube, Gmail, Fiverr...)',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: userCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Username / email',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: passCtrl,
                  obscureText: !showPassword,
                  onChanged: (v) => setLocal(
                    () => strength = PasswordGenerator.strengthScore(v),
                  ),
                  decoration: InputDecoration(
                    labelText: existing == null
                        ? 'Password'
                        : 'Naya password (khaali = purana rahega)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: Icon(
                        showPassword
                            ? Icons.visibility_off_rounded
                            : Icons.visibility_rounded,
                      ),
                      onPressed: () =>
                          setLocal(() => showPassword = !showPassword),
                    ),
                  ),
                ),
                if (passCtrl.text.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(
                      'Mazbooti: ${PasswordGenerator.strengthLabel(strength)}',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                Wrap(
                  spacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: () {
                        passCtrl.text = PasswordGenerator.generate();
                        setLocal(
                          () => strength = PasswordGenerator.strengthScore(
                            passCtrl.text,
                          ),
                        );
                      },
                      icon: const Icon(Icons.casino_rounded, size: 16),
                      label: const Text('Mazboot banao'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        passCtrl.text = PasswordGenerator.generate(
                          pronounceable: true,
                        );
                        setLocal(
                          () => strength = PasswordGenerator.strengthScore(
                            passCtrl.text,
                          ),
                        );
                      },
                      icon: const Icon(Icons.record_voice_over_rounded, size: 16),
                      label: const Text('Yaad rakhne wala'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: packagesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'App package (com.google.android.youtube)',
                    helperText:
                        'Rose sirf isi app me bharegi — phishing protection',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: domainsCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Website domain (youtube.com)',
                    helperText: 'Browser me sirf isi domain par bharegi',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: totpCtrl,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: existing?.hasTotp == true
                        ? 'Authenticator (TOTP) secret — khaali = purana'
                        : 'Authenticator (TOTP) secret (optional)',
                    border: const OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: notesCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Note (password yahan mat likho)',
                    border: OutlineInputBorder(),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Trusted app — bina confirm bharo'),
                  subtitle: const Text(
                    'Sirf jab vault unlocked ho. Dhyaan se on karo',
                  ),
                  value: trusted,
                  onChanged: (v) => setLocal(() => trusted = v),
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
              child: const Text('Save karo'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;

    List<String> splitList(String raw) => raw
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    final res = await c.vaultUpsertUi({
      if (existing != null) 'id': existing.id,
      'title': titleCtrl.text.trim(),
      'username': userCtrl.text.trim(),
      'password': passCtrl.text,
      'totp': totpCtrl.text.trim(),
      'packages': splitList(packagesCtrl.text),
      'domains': splitList(domainsCtrl.text),
      'notes': notesCtrl.text.trim(),
      'trusted': trusted,
    });
    _snack(
      res['ok'] == true
          ? 'Save ho gaya. Rose ko password kabhi dikhega nahi'
          : res['error']?.toString() ?? 'Save nahi hua',
    );
    await _reload();
  }

  Future<void> _reveal(CredentialMeta entry) async {
    final res = await c.vaultRevealForUi(entry.id);
    if (!mounted) return;
    if (res['ok'] != true) {
      _snack(res['error']?.toString() ?? 'Password nahi dikha');
      return;
    }
    final password = res['password']?.toString() ?? '';
    var secondsLeft = 15;
    Timer? timer;
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          timer ??= Timer.periodic(const Duration(seconds: 1), (t) {
            secondsLeft--;
            if (secondsLeft <= 0) {
              t.cancel();
              if (ctx.mounted) Navigator.pop(ctx);
            } else if (ctx.mounted) {
              setLocal(() {});
            }
          });
          return AlertDialog(
            title: Text('"${entry.title}" ka password'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  password,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '$secondsLeft second me apne aap chhup jayega',
                  style: const TextStyle(fontSize: 12),
                ),
              ],
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Chhupao'),
              ),
            ],
          );
        },
      ),
    );
    timer?.cancel();
  }

  Future<void> _copy(CredentialMeta entry, String field) async {
    final res = await c.vaultCopyFieldUi(entry.id, field);
    _snack(
      res['ok'] == true
          ? 'Copy ho gaya — 30 second me clipboard saaf ho jayega'
          : res['error']?.toString() ?? 'Copy nahi hua',
    );
  }

  Future<void> _delete(CredentialMeta entry) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('"${entry.title}" delete karun?'),
        content: const Text('Ye login hamesha ke liye chala jayega.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Nahi'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (yes != true) return;
    await c.vaultDeleteUi(entry.id);
    await _reload();
  }

  Future<void> _health() async {
    final res = await c.vaultHealthUi();
    if (!mounted) return;
    final issues = ((res['issues'] as List?) ?? []).whereType<Map>().toList();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Password health'),
        content: issues.isEmpty
            ? const Text('Sab theek hai — koi kamzor ya duplicate password nahi.')
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final issue in issues)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 6),
                      child: Text('• ${issue['title']}: ${issue['issue']}'),
                    ),
                ],
              ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
  }

  Future<void> _export() async {
    final password = await _passwordDialog(
      title: 'Vault export password',
      hint: 'Export password (8+ characters)',
      action: 'Export',
    );
    if (password == null || password.isEmpty) return;
    final res = await c.vaultExportUi(password);
    if (!mounted) return;
    if (res['ok'] != true) {
      _snack(res['error']?.toString() ?? 'Export nahi hua');
      return;
    }
    final envelope = res['envelope']?.toString() ?? '';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Encrypted vault backup'),
        content: SingleChildScrollView(
          child: SelectableText(
            envelope,
            style: const TextStyle(fontSize: 11),
          ),
        ),
        actions: [
          OutlinedButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: envelope));
              if (ctx.mounted) Navigator.pop(ctx);
              _snack('Copy ho gaya — surakshit jagah rakho');
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
            label: const Text('Copy karo'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Band karo'),
          ),
        ],
      ),
    );
  }

  Future<void> _import() async {
    final envelopeCtrl = TextEditingController();
    var replace = false;
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) => AlertDialog(
          title: const Text('Vault backup lao'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: envelopeCtrl,
                maxLines: 5,
                decoration: const InputDecoration(
                  labelText: 'Encrypted backup text paste karo',
                  border: OutlineInputBorder(),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Purana vault replace karo'),
                subtitle: const Text('Band = merge (duplicates skip)'),
                value: replace,
                onChanged: (v) => setLocal(() => replace = v),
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
              child: const Text('Aage badho'),
            ),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    final password = await _passwordDialog(
      title: 'Export password',
      hint: 'Backup ka password',
      action: 'Import',
    );
    if (password == null || password.isEmpty) return;
    final res = await c.vaultImportUi(
      envelopeCtrl.text.trim(),
      password,
      replace: replace,
    );
    _snack(
      res['ok'] == true
          ? 'Import ho gaya: ${res['added']} naye, ${res['skipped']} skip'
          : res['error']?.toString() ?? 'Import nahi hua',
    );
    await _reload();
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Credential Locker'),
        actions: [
          if (_unlocked) ...[
            IconButton(
              tooltip: 'Password health',
              icon: const Icon(Icons.health_and_safety_rounded),
              onPressed: _health,
            ),
            IconButton(
              tooltip: 'Vault lock karo',
              icon: const Icon(Icons.lock_rounded),
              onPressed: () async {
                await c.vaultLockUi();
                await _reload();
              },
            ),
          ],
        ],
      ),
      floatingActionButton: _unlocked
          ? FloatingActionButton.extended(
              onPressed: () => _editEntry(),
              icon: const Icon(Icons.add_rounded),
              label: const Text('Login add karo'),
            )
          : null,
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : !_exists
          ? _setupView()
          : !_unlocked
          ? _lockedView()
          : _unlockedView(),
    );
  }

  Widget _setupView() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.lock_person_rounded, size: 56),
        const SizedBox(height: 14),
        const Text(
          'Password locker jo Rose use karegi, dekhegi nahi',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 10),
        const Text(
          'Apne logins yahan save karo. Jab login screen aaye, bolo '
          '"password bhar do" — confirm card ke baad Rose seedha field '
          'me bhar degi. Password Rose ko, model ko, ya chat me kabhi '
          'dikhega hi nahi.\n\n'
          'Master password bhool gaye to recovery nahi hai — '
          'kahin surakshit likh kar rakho.',
        ),
        const SizedBox(height: 18),
        FilledButton.icon(
          onPressed: _createVault,
          icon: const Icon(Icons.key_rounded),
          label: const Text('Master password set karo'),
        ),
      ],
    );
  }

  Widget _lockedView() {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        const Icon(Icons.lock_rounded, size: 56),
        const SizedBox(height: 14),
        const Text(
          'Locker band hai',
          style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 8),
        Text(
          '${c.vaultEntryCount} logins saved hain. Unlock karne ke baad '
          'Rose $_autoLockMinutes minute tak login bhar sakti hai, '
          'phir apne aap lock ho jayega.',
        ),
        const SizedBox(height: 18),
        if (_biometricEnabled)
          FilledButton.icon(
            onPressed: _unlockBiometric,
            icon: const Icon(Icons.fingerprint_rounded),
            label: const Text('Biometric se unlock karo'),
          ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _unlockMaster,
          icon: const Icon(Icons.key_rounded),
          label: const Text('Master password se unlock karo'),
        ),
      ],
    );
  }

  Widget _unlockedView() {
    final entries = _filtered;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF13251C),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Text(
            'Unlocked — $_autoLockMinutes minute me auto-lock. '
            'Login screen par bolo "password bhar do".',
            style: const TextStyle(fontSize: 13),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _searchCtrl,
          onChanged: (v) => setState(() => _query = v),
          decoration: const InputDecoration(
            hintText: 'Login dhundho...',
            prefixIcon: Icon(Icons.search_rounded),
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 28),
            child: Text(
              'Abhi koi login saved nahi hai. Neeche "Login add karo" '
              'dabao, app package ya website domain zaroor daalo taaki '
              'Rose sahi jagah hi bhare.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final entry in entries)
          Card(
            child: ListTile(
              leading: const Icon(Icons.key_rounded),
              title: Text(
                entry.title,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              subtitle: Text(
                [
                  if (entry.usernameHint.isNotEmpty) entry.usernameHint,
                  entry.targetLabel,
                  if (entry.hasTotp) 'Authenticator on',
                  if (entry.trusted) 'Trusted',
                ].join(' • '),
              ),
              trailing: PopupMenuButton<String>(
                onSelected: (action) {
                  switch (action) {
                    case 'edit':
                      _editEntry(entry);
                    case 'reveal':
                      _reveal(entry);
                    case 'copyUser':
                      _copy(entry, 'username');
                    case 'copyPass':
                      _copy(entry, 'password');
                    case 'copyTotp':
                      _copy(entry, 'totp');
                    case 'delete':
                      _delete(entry);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(value: 'edit', child: Text('Badlo')),
                  const PopupMenuItem(
                    value: 'reveal',
                    child: Text('Password dekho (biometric)'),
                  ),
                  const PopupMenuItem(
                    value: 'copyUser',
                    child: Text('Username copy karo'),
                  ),
                  const PopupMenuItem(
                    value: 'copyPass',
                    child: Text('Password copy karo (biometric)'),
                  ),
                  if (entry.hasTotp)
                    const PopupMenuItem(
                      value: 'copyTotp',
                      child: Text('Authenticator code copy karo'),
                    ),
                  const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
              onTap: () => _editEntry(entry),
            ),
          ),
        const SizedBox(height: 18),
        const Text(
          'Settings',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Biometric unlock'),
          subtitle: const Text('Fingerprint/face se locker kholo'),
          value: _biometricEnabled,
          onChanged: (v) async {
            final res = v
                ? await c.vaultEnableBiometricUi()
                : await c.vaultDisableBiometricUi();
            _snack(
              res['ok'] == true
                  ? (v ? 'Biometric unlock on' : 'Biometric unlock off')
                  : res['error']?.toString() ?? 'Nahi hua',
            );
            await _reload();
          },
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Auto-lock'),
          subtitle: Text('$_autoLockMinutes minute baad apne aap band'),
          trailing: DropdownButton<int>(
            value: _autoLockMinutes,
            items: const [1, 2, 5, 10, 30]
                .map((m) => DropdownMenuItem(value: m, child: Text('$m min')))
                .toList(),
            onChanged: (v) async {
              if (v == null) return;
              await c.vaultSetAutoLockUi(v);
              await _reload();
            },
          ),
        ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: _export,
              icon: const Icon(Icons.upload_rounded, size: 16),
              label: const Text('Encrypted export'),
            ),
            OutlinedButton.icon(
              onPressed: _import,
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Backup lao'),
            ),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'Vault memory backup me shamil nahi hota — iska alag '
          'encrypted export hai. MCP/PC se locker kabhi access nahi hota.',
          style: TextStyle(fontSize: 12),
        ),
      ],
    );
  }
}
