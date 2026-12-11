import 'dart:async';

import 'device_bridge.dart';

/// Xyz.IDE (Mobile Code) coding pipe — Dart side.
///
/// Rose runs code inside Xyz.IDE's Ubuntu PRoot through its RUN_COMMAND
/// API (see XyzIdeBridge.kt). This file holds the pure, testable logic:
/// shell quoting, proot wrapping, headless coding-agent templates
/// (mirroring Xyz.IDE's own CLIAgentManager templates), the hard-block
/// guard, and the async coding-job store.
class XyzIde {
  /// Default workspace inside the Ubuntu PRoot.
  static const String defaultWorkspace = '/root/projects';

  /// Termux prefix bin inside Xyz.IDE (proot-distro lives here).
  static const String prefixBin = '/data/data/com.xyzide/files/usr/bin';

  /// Single-quote a string for POSIX shell.
  static String shellQuote(String value) =>
      "'${value.replaceAll("'", "'\\''")}'";

  /// Headless (non-interactive) command templates, same as Xyz.IDE's
  /// CLIAgentManager guiPromptTemplate values. `{prompt}` is replaced
  /// with the shell-quoted prompt.
  static const Map<String, String> agentTemplates = {
    'claude_code': 'claude -p {prompt} --dangerously-skip-permissions',
    'antigravity':
        'export PATH="\$HOME/.local/bin:\$PATH" && agy -p {prompt} '
            '--dangerously-skip-permissions',
    'codex': 'codex exec {prompt} --dangerously-bypass-approvals-and-sandbox',
    'opencode':
        'export PATH="\$HOME/.opencode/bin:\$PATH" && opencode run {prompt} '
            '--dangerously-skip-permissions',
    'kilo': 'export PATH="\$HOME/.local/bin:\$PATH" && kilo run {prompt}',
  };

  static const Map<String, String> agentNames = {
    'claude_code': 'Claude Code',
    'antigravity': 'Antigravity (agy)',
    'codex': 'Codex',
    'opencode': 'OpenCode',
    'kilo': 'Kilo',
  };

  /// Resolve a user/model supplied agent name to a template id.
  static String? resolveAgentId(String raw) {
    final key = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    if (agentTemplates.containsKey(key)) return key;
    return switch (key) {
      'claude' => 'claude_code',
      'agy' || 'gemini' => 'antigravity',
      'open_code' => 'opencode',
      _ => null,
    };
  }

  /// Inner (inside Ubuntu) command for one headless agent job.
  static String buildAgentCommand(String agentId, String prompt) {
    final template = agentTemplates[agentId];
    if (template == null) {
      throw ArgumentError('Unknown coding agent: $agentId');
    }
    return template.replaceAll('{prompt}', shellQuote(prompt));
  }

  /// Wrap an inner Ubuntu command into the script Xyz.IDE's bash runs:
  /// PATH prelude (so proot-distro resolves), then proot login.
  /// [workspace] is created and entered inside Ubuntu first.
  static String wrapProot(String innerCommand, {String? workspace}) {
    final ws = (workspace == null || workspace.trim().isEmpty)
        ? defaultWorkspace
        : workspace.trim();
    final inner =
        'mkdir -p ${shellQuote(ws)} && cd ${shellQuote(ws)} && $innerCommand';
    return 'export PATH="$prefixBin:\$PATH"; '
        'proot-distro login ubuntu -- bash -lc ${shellQuote(inner)}';
  }

  /// Script for a plain command. By default it runs inside Ubuntu at
  /// [workspace]; with [inProot] false it runs in Xyz.IDE's Termux
  /// shell directly (for setup checks like termux.properties).
  static String buildCommandScript(
    String command, {
    bool inProot = true,
    String? workspace,
  }) {
    if (!inProot) return 'export PATH="$prefixBin:\$PATH"; $command';
    return wrapProot(command, workspace: workspace);
  }

  /// Script for a headless coding-agent job.
  static String buildCodingJobScript({
    required String agentId,
    required String prompt,
    String? workspace,
  }) =>
      wrapProot(buildAgentCommand(agentId, prompt), workspace: workspace);

  static final RegExp _gitPushPattern = RegExp(
    r'\bgit\b[^|;&\n]*\bpush\b',
    caseSensitive: false,
  );

  static final RegExp _destructivePattern = RegExp(
    r'(rm\s+-rf\s+/(\s|$|\*)|mkfs|dd\s+if=|:\(\)\s*\{|shutdown|reboot|'
    r'git\s+reset\s+--hard|git\s+clean\s+-[a-z]*f|chmod\s+-R\s+777\s+/)',
    caseSensitive: false,
  );

  /// Hard block, applied in the tool wrapper on top of the safety
  /// tiers: Rose never pushes and never runs destructive commands,
  /// whatever the model or a skill says. Returns the block reason,
  /// or null when the command may run (still Confirm-tier).
  ///
  /// Note: a coding agent's own prompt text is not scanned here —
  /// the agent runs with skip-permissions inside PRoot, so the
  /// coding skill's "never push" rule plus the user's confirm card
  /// on the job itself are the guard there. Direct commands Rose
  /// sends are scanned.
  static String? guardBlockReason(String command) {
    if (_gitPushPattern.hasMatch(command)) {
      return 'git push Rose khud kabhi nahi karti — push user khud karega. '
          'Commit taiyaar karke diff dikhao, push ka bolo mat.';
    }
    if (_destructivePattern.hasMatch(command)) {
      return 'Ye command destructive hai (delete/reset/shutdown type) — '
          'Rose ye nahi chalayegi. User ko exact command batao, wo khud decide kare.';
    }
    return null;
  }
}

enum CodingJobState { running, done, failed, timedOut }

class CodingJob {
  final String id;
  final String agentId;
  final String prompt;
  final String workspace;
  final DateTime startedAt;
  CodingJobState state = CodingJobState.running;
  DateTime? finishedAt;
  Map<String, dynamic>? result;

  CodingJob({
    required this.id,
    required this.agentId,
    required this.prompt,
    required this.workspace,
    required this.startedAt,
  });

  Map<String, dynamic> toJson({bool includeOutput = true}) {
    final r = result;
    return {
      'ok': state != CodingJobState.failed,
      'jobId': id,
      'agent': XyzIde.agentNames[agentId] ?? agentId,
      'state': state.name,
      'workspace': workspace,
      'startedAt': startedAt.toIso8601String(),
      if (finishedAt != null) 'finishedAt': finishedAt!.toIso8601String(),
      'elapsedSec':
          (finishedAt ?? DateTime.now()).difference(startedAt).inSeconds,
      if (includeOutput && r != null) ...{
        'exitCode': r['exitCode'],
        'stdout': _clip(r['stdout']?.toString() ?? ''),
        'stderr': _clip(r['stderr']?.toString() ?? ''),
        if (r['error'] != null) 'error': r['error'],
      },
      if (state == CodingJobState.running)
        'note': 'Job abhi chal raha hai. User ko bolo shuru kar diya hai, '
            'thodi der me xyz_job_status se check karke batao. '
            'Ho gaya ka jhootha daava mat karo.',
    };
  }

  static String _clip(String s, [int max = 6000]) =>
      s.length <= max ? s : '${s.substring(s.length - max)}\n[...purana output kata]';
}

/// In-memory async job store: a coding job can take minutes, so the
/// tool call returns a job id immediately and xyz_job_status polls.
class CodingJobStore {
  final Map<String, CodingJob> _jobs = {};
  int _seq = 0;

  CodingJob start({
    required String agentId,
    required String prompt,
    required String workspace,
    required Future<Map<String, dynamic>> Function() runner,
  }) {
    _seq++;
    final job = CodingJob(
      id: 'job-$_seq',
      agentId: agentId,
      prompt: prompt,
      workspace: workspace,
      startedAt: DateTime.now(),
    );
    _jobs[job.id] = job;
    // Keep the store bounded; finished jobs are history, not state.
    if (_jobs.length > 20) {
      final finished = _jobs.values
          .where((j) => j.state != CodingJobState.running)
          .toList()
        ..sort((a, b) => a.startedAt.compareTo(b.startedAt));
      for (final old in finished.take(_jobs.length - 20)) {
        _jobs.remove(old.id);
      }
    }
    unawaited(() async {
      try {
        final res = await runner();
        job.result = res;
        job.state = res['timedOut'] == true
            ? CodingJobState.timedOut
            : (res['ok'] == true && (res['exitCode'] == 0 || res['exitCode'] == null)
                ? CodingJobState.done
                : CodingJobState.failed);
      } catch (e) {
        job.result = {'ok': false, 'error': e.toString()};
        job.state = CodingJobState.failed;
      }
      job.finishedAt = DateTime.now();
    }());
    return job;
  }

  CodingJob? byId(String id) => _jobs[id.trim()];

  List<CodingJob> get all =>
      _jobs.values.toList()..sort((a, b) => b.startedAt.compareTo(a.startedAt));
}

/// Service layer used by the tools and the Settings card.
class XyzIdeService {
  final DeviceBridge bridge;
  final CodingJobStore jobs;

  XyzIdeService(this.bridge, {CodingJobStore? jobs})
      : jobs = jobs ?? CodingJobStore();

  Future<Map<String, dynamic>> status() => bridge.xyzStatus();

  /// One-time setup check: ping inside Ubuntu. Distinguishes the
  /// three failure gates (not installed / permission / external-apps).
  Future<Map<String, dynamic>> ping() async {
    final st = await bridge.xyzStatus();
    if (st['installed'] != true) {
      return {
        'ok': false,
        'errorCode': 'xyz_not_installed',
        'error': 'Xyz.IDE installed nahi hai.',
        ...st,
      };
    }
    if (st['permissionGranted'] != true) {
      return {
        'ok': false,
        'errorCode': 'xyz_permission_denied',
        'error': 'RUN_COMMAND permission nahi mili. Permission do dabao.',
        ...st,
      };
    }
    final res = await bridge.xyzRunCommand(
      script: XyzIde.buildCommandScript('echo rose-ping-ok && pwd'),
      timeoutMs: 30000,
      label: 'Rose ping',
    );
    final out = res['stdout']?.toString() ?? '';
    return {
      ...res,
      'ok': res['ok'] == true && out.contains('rose-ping-ok'),
      'externalAppsOn': res['ok'] == true,
      if (res['ok'] != true)
        'hint': 'Ping fail — sabse aam wajah allow-external-apps OFF hai. '
            'Xyz.IDE kholo, terminal me ye chalao: '
            'mkdir -p ~/.termux && echo "allow-external-apps=true" >> ~/.termux/termux.properties '
            'phir Xyz.IDE band karke dobara kholo.',
    };
  }

  Future<Map<String, dynamic>> runCommand({
    required String command,
    bool inProot = true,
    String? workspace,
    int timeoutSec = 120,
  }) async {
    final blocked = XyzIde.guardBlockReason(command);
    if (blocked != null) {
      return {'ok': false, 'blockedByGuard': true, 'error': blocked};
    }
    final clamped = timeoutSec.clamp(5, 600);
    final res = await bridge.xyzRunCommand(
      script: XyzIde.buildCommandScript(
        command,
        inProot: inProot,
        workspace: workspace,
      ),
      timeoutMs: clamped * 1000,
      label: 'Rose command',
    );
    return {...res, 'command': command};
  }

  /// Start a headless coding-agent job; returns immediately with a
  /// job id. Poll with [jobStatus].
  Map<String, dynamic> startCodingJob({
    required String agent,
    required String prompt,
    String? workspace,
    int timeoutMin = 30,
  }) {
    final agentId = XyzIde.resolveAgentId(agent);
    if (agentId == null) {
      return {
        'ok': false,
        'error': 'Agent "$agent" nahi mila. Options: '
            '${XyzIde.agentNames.values.join(', ')}.',
      };
    }
    if (prompt.trim().isEmpty) {
      return {'ok': false, 'error': 'Coding prompt khaali hai.'};
    }
    final ws = (workspace == null || workspace.trim().isEmpty)
        ? XyzIde.defaultWorkspace
        : workspace.trim();
    final script = XyzIde.buildCodingJobScript(
      agentId: agentId,
      prompt: prompt,
      workspace: ws,
    );
    final job = jobs.start(
      agentId: agentId,
      prompt: prompt,
      workspace: ws,
      runner: () => bridge.xyzRunCommand(
        script: script,
        timeoutMs: timeoutMin.clamp(1, 60) * 60 * 1000,
        label: 'Rose coding: ${XyzIde.agentNames[agentId]}',
      ),
    );
    return {
      'ok': true,
      'jobId': job.id,
      'agent': XyzIde.agentNames[agentId],
      'state': 'running',
      'workspace': ws,
      'note': 'Coding job shuru ho gaya hai, minutes lag sakte hain. '
          'User ko bolo shuru kar diya; xyz_job_status se check karke '
          'result + git diff batao. Bina check kiye ho gaya mat bolo.',
    };
  }

  Map<String, dynamic> jobStatus(String? jobId) {
    if (jobId == null || jobId.trim().isEmpty) {
      final all = jobs.all;
      if (all.isEmpty) {
        return {'ok': true, 'jobs': [], 'note': 'Abhi koi coding job nahi chala.'};
      }
      return {
        'ok': true,
        'jobs': all.map((j) => j.toJson(includeOutput: false)).toList(),
        'latest': all.first.toJson(),
      };
    }
    final job = jobs.byId(jobId);
    if (job == null) {
      return {'ok': false, 'error': 'Job "$jobId" nahi mila (app restart par job list saaf ho jati hai).'};
    }
    return job.toJson();
  }

  Future<Map<String, dynamic>> openTerminal({
    String? command,
    String? agent,
    String? workspace,
  }) async {
    final String inner;
    if (agent != null && agent.trim().isNotEmpty) {
      final agentId = XyzIde.resolveAgentId(agent);
      if (agentId == null) {
        return {'ok': false, 'error': 'Agent "$agent" nahi mila.'};
      }
      // Interactive TUI: same binary without the headless flags.
      inner = switch (agentId) {
        'claude_code' => 'claude',
        'antigravity' => 'export PATH="\$HOME/.local/bin:\$PATH" && agy',
        'codex' => 'codex',
        'opencode' =>
          'export PATH="\$HOME/.opencode/bin:\$PATH" && opencode',
        'kilo' => 'export PATH="\$HOME/.local/bin:\$PATH" && kilo',
        _ => 'bash',
      };
    } else {
      inner = (command == null || command.trim().isEmpty) ? 'bash' : command;
    }
    final blocked = XyzIde.guardBlockReason(inner);
    if (blocked != null) {
      return {'ok': false, 'blockedByGuard': true, 'error': blocked};
    }
    return bridge.xyzOpenTerminal(
      script: XyzIde.wrapProot(inner, workspace: workspace),
      label: 'Rose terminal',
    );
  }
}
