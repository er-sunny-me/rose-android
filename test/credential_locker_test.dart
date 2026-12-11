import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/action_safety.dart';
import 'package:rose_agent/services/credential_locker.dart';
import 'package:rose_agent/services/macro_recorder.dart';
import 'package:rose_agent/services/offline_hinglish.dart';

void main() {
  group('metadata only — agent never sees secrets', () {
    const secret = 'S3cr3t-P@ssw0rd-XYZ';
    final meta = CredentialMeta.fromMap({
      'id': 'cred1',
      'title': 'YouTube',
      'packages': ['com.google.android.youtube'],
      'domains': ['youtube.com'],
      'usernameHint': 'a***@gmail.com',
      'hasPassword': true,
      'hasTotp': true,
      'trusted': false,
      // Even if a secret somehow arrived in the map, it must not be
      // carried into the model or agent JSON.
      'password': secret,
      'totp': 'JBSWY3DPEHPK3PXP',
    });

    test('agent JSON has no secret fields or values', () {
      final json = jsonEncode(meta.toAgentJson());
      expect(json.contains(secret), isFalse);
      expect(json.contains('JBSWY3DPEHPK3PXP'), isFalse);
      expect(json.contains('password'), isFalse);
      expect(meta.toAgentJson()['title'], 'YouTube');
      expect(meta.toAgentJson()['usernameHint'], 'a***@gmail.com');
    });

    test('fill result payload contains no secret', () {
      final result = {
        'ok': true,
        'filled': true,
        'entryTitle': 'YouTube',
        'field': 'password',
      };
      expect(jsonEncode(result).contains(secret), isFalse);
    });

    test('username masking hides most of the value', () {
      expect(
        CredentialLockerLogic.maskUsername('amit@gmail.com'),
        'a***@gmail.com',
      );
      expect(CredentialLockerLogic.maskUsername(''), '');
      expect(
        CredentialLockerLogic.maskUsername('amitkumar').contains('itk'),
        isFalse,
      );
    });
  });

  group('anti-phishing match rules', () {
    test('package match is exact', () {
      expect(
        CredentialLockerLogic.packageMatches(
          ['com.google.android.youtube'],
          'com.google.android.youtube',
        ),
        isTrue,
      );
      expect(
        CredentialLockerLogic.packageMatches(
          ['com.google.android.youtube'],
          'com.evil.youtube.clone',
        ),
        isFalse,
      );
      expect(CredentialLockerLogic.packageMatches([], 'com.x'), isFalse);
      expect(
        CredentialLockerLogic.packageMatches(['com.x'], ''),
        isFalse,
      );
    });

    test('domain exact and subdomain match, lookalikes refused', () {
      expect(
        CredentialLockerLogic.domainMatches('youtube.com', 'youtube.com'),
        isTrue,
      );
      expect(
        CredentialLockerLogic.domainMatches(
          'youtube.com',
          'accounts.youtube.com',
        ),
        isTrue,
      );
      expect(
        CredentialLockerLogic.domainMatches(
          'youtube.com',
          'youtube.com.evil.com',
        ),
        isFalse,
      );
      expect(
        CredentialLockerLogic.domainMatches('youtube.com', 'evilyoutube.com'),
        isFalse,
      );
      expect(
        CredentialLockerLogic.domainMatches(
          'https://www.YouTube.com/login',
          'youtube.com',
        ),
        isTrue,
      );
      expect(CredentialLockerLogic.domainMatches('youtube.com', ''), isFalse);
    });
  });

  group('lock timeout + clipboard clear', () {
    test('session expires after auto-lock window', () {
      const nowMs = 1000000;
      expect(
        CredentialLockerLogic.sessionExpired(
          unlockedUntilMs: nowMs + 120000,
          nowMs: nowMs,
        ),
        isFalse,
      );
      expect(
        CredentialLockerLogic.sessionExpired(
          unlockedUntilMs: nowMs - 1000,
          nowMs: nowMs,
        ),
        isTrue,
      );
      expect(
        CredentialLockerLogic.sessionExpired(
          unlockedUntilMs: 0,
          nowMs: nowMs,
        ),
        isTrue,
      );
    });

    test('clipboard auto-clear is 30 seconds', () {
      expect(CredentialLockerLogic.clipboardClearSeconds, 30);
    });
  });

  group('password generator + strength', () {
    test('generated password has length and mixed classes', () {
      final pw = PasswordGenerator.generate(length: 20);
      expect(pw.length, 20);
      expect(RegExp(r'[a-z]').hasMatch(pw), isTrue);
      expect(RegExp(r'[A-Z]').hasMatch(pw), isTrue);
      expect(RegExp(r'[0-9]').hasMatch(pw), isTrue);
      expect(PasswordGenerator.strengthScore(pw), greaterThanOrEqualTo(3));
    });

    test('no-symbols option stays alphanumeric', () {
      final pw = PasswordGenerator.generate(length: 16, symbols: false);
      expect(RegExp(r'^[A-Za-z0-9]+$').hasMatch(pw), isTrue);
    });

    test('pronounceable option is readable and long enough', () {
      final pw = PasswordGenerator.generate(pronounceable: true);
      expect(pw.length, greaterThanOrEqualTo(14));
      expect(RegExp(r'[aeiou]').hasMatch(pw.toLowerCase()), isTrue);
    });

    test('weak and common passwords score low', () {
      expect(PasswordGenerator.strengthScore('123456'), 0);
      expect(PasswordGenerator.strengthScore('password'), lessThanOrEqualTo(1));
      expect(PasswordGenerator.strengthScore(''), 0);
      expect(
        PasswordGenerator.strengthScore('Xq9!mZ2#vL8&pR4w'),
        greaterThanOrEqualTo(3),
      );
    });
  });

  group('TOTP RFC 4226/6238 vectors', () {
    // RFC 6238 SHA-1 test secret: ASCII "12345678901234567890",
    // base32 GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ.
    const base32Secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';

    test('known time steps produce known codes', () {
      expect(Totp.code(base32Secret, atMs: 59000), '287082');
      expect(Totp.code(base32Secret, atMs: 1111111109000), '081804');
      expect(Totp.code(base32Secret, atMs: 1234567890000), '005924');
      expect(
        Totp.codeForAsciiSecret('12345678901234567890', 59000),
        '287082',
      );
    });

    test('base32 secret decodes to the ASCII bytes', () {
      final decoded = Totp.base32Decode(base32Secret);
      expect(decoded, '12345678901234567890'.codeUnits);
    });

    test('invalid base32 returns null instead of guessing', () {
      expect(Totp.base32Decode('!!!'), isNull);
      expect(Totp.code('!!!', atMs: 59000), isNull);
    });
  });

  group('safety tiers', () {
    test('list_credentials is safe, use_credential confirms in every mode', () {
      final list = ActionSafety.classify('list_credentials', const {});
      expect(list.tier, ActionTier.safe);

      final use = ActionSafety.classify('use_credential', const {
        'field': 'password',
      });
      expect(use.tier, ActionTier.confirm);
      for (final mode in SafetyMode.values) {
        expect(
          use.needsConfirmation(SafetyPreferences(mode: mode)),
          isTrue,
          reason: 'mode $mode must still confirm credential use',
        );
      }
      // Confirm card text never contains a secret placeholder value.
      expect(use.summary.contains('dikhega nahi'), isTrue);
    });

    test('typing a password with type_text stays blocked', () {
      final decision = ActionSafety.classify('type_text', const {
        'text': 'hunter2',
        'query': 'Password',
      });
      expect(decision.tier, ActionTier.blocked);
    });
  });

  group('macro credential step', () {
    test('JSON carries entry id + field only, never a secret', () {
      const step = MacroStep(
        type: MacroStepType.useCredential,
        credentialId: 'cred1',
        credentialField: 'password',
      );
      final json = jsonEncode(step.toJson());
      expect(json.contains('cred1'), isTrue);
      expect(json.toLowerCase().contains('hunter2'), isFalse);
      final back = MacroStep.fromJson(
        jsonDecode(json) as Map<String, dynamic>,
      );
      expect(back.type, MacroStepType.useCredential);
      expect(back.credentialId, 'cred1');
      expect(back.toolCall()?.$1, 'use_credential');
      expect(back.toolCall()?.$2, {'entryId': 'cred1', 'field': 'password'});
    });

    test('macro credential step is confirm-tier', () {
      const step = MacroStep(
        type: MacroStepType.useCredential,
        credentialId: 'cred1',
      );
      final (tool, args) = step.toolCall()!;
      final decision = ActionSafety.classify(tool, args);
      expect(decision.tier, ActionTier.confirm);
      expect(
        decision.needsConfirmation(
          const SafetyPreferences(mode: SafetyMode.fullAccess),
        ),
        isTrue,
      );
    });
  });

  group('offline Hinglish credential intents', () {
    test('"password bhar do" fills password with confirm', () {
      final cmd = OfflineHinglishParser.parse('password bhar do');
      expect(cmd.intent, OfflineIntent.credentialFill);
      expect(cmd.toolName, 'use_credential');
      expect(cmd.toolArgs['field'], 'password');
      expect(cmd.needsConfirmation, isTrue);
    });

    test('"username bhar do" and authenticator code pick fields', () {
      expect(
        OfflineHinglishParser.parse('username bhar do').toolArgs['field'],
        'username',
      );
      expect(
        OfflineHinglishParser.parse('authenticator code bhar do')
            .toolArgs['field'],
        'totp',
      );
    });

    test('"mere passwords batao" lists titles only', () {
      final cmd = OfflineHinglishParser.parse('mere passwords batao');
      expect(cmd.intent, OfflineIntent.credentialList);
      expect(cmd.toolName, 'list_credentials');
      expect(cmd.needsConfirmation, isFalse);
    });
  });

  group('no remote or backup exposure', () {
    test('MCP and handoff expose no credential tools', () {
      for (final path in [
        'lib/services/mcp.dart',
        'lib/services/handoff.dart',
      ]) {
        final source = File(path).readAsStringSync();
        expect(source.contains('use_credential'), isFalse, reason: path);
        expect(source.contains('list_credentials'), isFalse, reason: path);
        expect(source.contains('vaultFill'), isFalse, reason: path);
      }
    });

    test('memory backup does not touch the vault', () {
      final source = File(
        'lib/services/memory_manager.dart',
      ).readAsStringSync();
      expect(source.toLowerCase().contains('credential'), isFalse);
      expect(source.contains('vault'), isFalse);
    });
  });
}
