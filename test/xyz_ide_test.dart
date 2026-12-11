import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/action_safety.dart';
import 'package:rose_agent/services/skills.dart';
import 'package:rose_agent/services/xyz_ide.dart';

void main() {
  group('XyzIde shell building', () {
    test('shellQuote escapes single quotes', () {
      expect(XyzIde.shellQuote('plain'), "'plain'");
      expect(XyzIde.shellQuote("it's"), "'it'\\''s'");
      expect(XyzIde.shellQuote('a; rm -rf /'), "'a; rm -rf /'");
    });

    test('agent templates mirror Xyz.IDE headless commands', () {
      expect(
        XyzIde.buildAgentCommand('claude_code', 'fix bug'),
        "claude -p 'fix bug' --dangerously-skip-permissions",
      );
      expect(
        XyzIde.buildAgentCommand('antigravity', 'fix bug'),
        contains('agy -p \'fix bug\' --dangerously-skip-permissions'),
      );
      expect(
        XyzIde.buildAgentCommand('codex', 'fix bug'),
        "codex exec 'fix bug' --dangerously-bypass-approvals-and-sandbox",
      );
      expect(
        XyzIde.buildAgentCommand('opencode', 'fix bug'),
        contains('opencode run \'fix bug\' --dangerously-skip-permissions'),
      );
      expect(
        XyzIde.buildAgentCommand('kilo', 'fix bug'),
        contains('kilo run \'fix bug\''),
      );
    });

    test('prompt with quotes cannot break out of the command', () {
      final cmd = XyzIde.buildAgentCommand(
        'claude_code',
        "'; rm -rf /; echo '",
      );
      expect(cmd, contains("'\\''; rm -rf /; echo '\\'''"));
      expect(cmd.startsWith('claude -p '), isTrue);
    });

    test('resolveAgentId accepts aliases, rejects unknown', () {
      expect(XyzIde.resolveAgentId('claude'), 'claude_code');
      expect(XyzIde.resolveAgentId('Claude Code'), 'claude_code');
      expect(XyzIde.resolveAgentId('agy'), 'antigravity');
      expect(XyzIde.resolveAgentId('opencode'), 'opencode');
      expect(XyzIde.resolveAgentId('gpt'), isNull);
    });

    test('wrapProot enters workspace inside Ubuntu', () {
      final script = XyzIde.wrapProot('git status',
          workspace: '/root/projects/my-app');
      expect(script, contains('proot-distro login ubuntu -- bash -lc'));
      // Inner script is single-quoted as a whole for bash -lc.
      expect(script, contains("mkdir -p '\\''/root/projects/my-app'\\''"));
      expect(script, contains('git status'));
      expect(script, contains(XyzIde.prefixBin));
    });

    test('wrapProot defaults workspace to /root/projects', () {
      expect(XyzIde.wrapProot('ls'), contains('/root/projects'));
    });

    test('buildCommandScript outside proot skips proot wrap', () {
      final script =
          XyzIde.buildCommandScript('echo hi', inProot: false);
      expect(script, isNot(contains('proot-distro')));
      expect(script, contains('echo hi'));
    });
  });

  group('XyzIde guard (hard block)', () {
    test('git push blocked in all spellings', () {
      expect(XyzIde.guardBlockReason('git push'), isNotNull);
      expect(XyzIde.guardBlockReason('git push origin main'), isNotNull);
      expect(
        XyzIde.guardBlockReason('cd app && git -C . push'),
        isNotNull,
      );
    });

    test('destructive commands blocked', () {
      expect(XyzIde.guardBlockReason('rm -rf /'), isNotNull);
      expect(XyzIde.guardBlockReason('git reset --hard HEAD~1'), isNotNull);
      expect(XyzIde.guardBlockReason('shutdown now'), isNotNull);
    });

    test('ordinary coding commands pass', () {
      expect(XyzIde.guardBlockReason('git status'), isNull);
      expect(XyzIde.guardBlockReason('git diff --stat'), isNull);
      expect(XyzIde.guardBlockReason('git commit -m "fix"'), isNull);
      expect(XyzIde.guardBlockReason('flutter test'), isNull);
      expect(XyzIde.guardBlockReason('rm -rf build'), isNull);
    });
  });

  group('CodingJobStore', () {
    test('job runs async and lands done with output', () async {
      final store = CodingJobStore();
      final job = store.start(
        agentId: 'claude_code',
        prompt: 'fix',
        workspace: '/root/projects/x',
        runner: () async =>
            {'ok': true, 'exitCode': 0, 'stdout': 'done', 'stderr': ''},
      );
      expect(job.state, CodingJobState.running);
      expect(job.toJson()['note'], contains('chal raha hai'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(job.state, CodingJobState.done);
      expect(job.toJson()['stdout'], 'done');
      expect(store.byId(job.id), same(job));
    });

    test('non-zero exit and timeout land failed/timedOut', () async {
      final store = CodingJobStore();
      final failed = store.start(
        agentId: 'codex',
        prompt: 'x',
        workspace: '/root/projects',
        runner: () async =>
            {'ok': true, 'exitCode': 1, 'stdout': '', 'stderr': 'boom'},
      );
      final timedOut = store.start(
        agentId: 'codex',
        prompt: 'x',
        workspace: '/root/projects',
        runner: () async =>
            {'ok': false, 'timedOut': true, 'error': 'timeout'},
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(failed.state, CodingJobState.failed);
      expect(timedOut.state, CodingJobState.timedOut);
    });
  });

  group('ActionSafety xyz tools', () {
    test('run_command and coding_job always confirm', () {
      final run = ActionSafety.classify('xyz_run_command', {
        'command': 'git status',
      });
      expect(run.tier, ActionTier.confirm);
      expect(run.alwaysConfirm, isTrue);

      final job = ActionSafety.classify('xyz_coding_job', {
        'agent': 'claude_code',
        'prompt': 'fix the bug',
      });
      expect(job.tier, ActionTier.confirm);
      expect(job.alwaysConfirm, isTrue);
      expect(job.summary, contains('claude_code'));
    });

    test('git push and destructive are blocked, even in Full Access', () {
      final push = ActionSafety.classify('xyz_run_command', {
        'command': 'git push origin main',
      });
      expect(push.tier, ActionTier.blocked);
      expect(
        push.needsConfirmation(
          const SafetyPreferences(mode: SafetyMode.fullAccess),
        ),
        isFalse,
      );
      expect(
        ActionSafety.classify('xyz_run_command', {
          'command': 'rm -rf /',
        }).tier,
        ActionTier.blocked,
      );
    });

    test('job_status and manage_skills are safe', () {
      expect(
        ActionSafety.classify('xyz_job_status', {}).tier,
        ActionTier.safe,
      );
      expect(
        ActionSafety.classify('manage_skills', {'action': 'list'}).tier,
        ActionTier.safe,
      );
    });
  });

  group('Skills', () {
    const md = '''
---
name: coding
description: Coding kaam ke liye
version: "1.0.0"
allowed-tools: [xyz_run_command, xyz_coding_job]
---

# Coding

Rule one.
''';

    test('parseSkillMarkdown reads frontmatter and body', () {
      final skill = parseSkillMarkdown(md);
      expect(skill.name, 'coding');
      expect(skill.description, 'Coding kaam ke liye');
      expect(skill.version, '1.0.0');
      expect(skill.allowedTools, ['xyz_run_command', 'xyz_coding_job']);
      expect(skill.body, contains('# Coding'));
      expect(skill.body, isNot(contains('allowed-tools')));
    });

    test('parseSkillMarkdown without frontmatter keeps body', () {
      final skill = parseSkillMarkdown('# Hello', fallbackName: 'x');
      expect(skill.name, 'x');
      expect(skill.body, '# Hello');
    });

    test('prompt section lists catalog and active body only', () {
      final coding = parseSkillMarkdown(md);
      final other = parseSkillMarkdown(
        '---\nname: research\ndescription: Research\n---\nResearch body',
      );
      final section =
          buildSkillsPromptSection([coding, other], {'coding'});
      expect(section, contains('- coding [ACTIVE]'));
      expect(section, contains('- research:'));
      expect(section, contains('ACTIVE SKILL: coding'));
      expect(section, contains('Rule one.'));
      expect(section, isNot(contains('Research body')));
      expect(buildSkillsPromptSection(const [], const {}), '');
    });
  });
}
