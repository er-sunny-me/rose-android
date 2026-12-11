import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/action_safety.dart';
import 'package:rose_agent/services/memory_manager.dart';
import 'package:rose_agent/services/offline_hinglish.dart';

RoseMemory mem(
  int id,
  String content, {
  String category = 'fact',
  int createdAtMs = 1000,
  int updatedAtMs = 1000,
  int? expiresAtMs,
  bool pinned = false,
  int importance = 3,
}) {
  return RoseMemory(
    id: id,
    content: content,
    category: category,
    createdAtMs: createdAtMs,
    updatedAtMs: updatedAtMs,
    expiresAtMs: expiresAtMs,
    pinned: pinned,
    importance: importance,
  );
}

String hexOf(List<int> b) =>
    b.map((e) => e.toRadixString(16).padLeft(2, '0')).join();

void main() {
  group('expiry + recall filtering', () {
    test('expired memories are excluded from recall, pinned stay listed', () {
      const now = 100000;
      final all = [
        mem(1, 'purani baat', expiresAtMs: now - 1),
        mem(2, 'taazi baat', expiresAtMs: now + 1000),
        mem(3, 'hamesha wali baat'),
        mem(4, 'pinned expired', expiresAtMs: now - 5, pinned: true),
      ];
      final recall = MemoryManagerLogic.recallable(all, now);
      expect(recall.map((m) => m.id), [2, 3]);
      // Manager list still shows everything, pinned first.
      final listed = MemoryManagerLogic.filterAndSort(all);
      expect(listed.first.id, 4);
      expect(listed.length, 4);
    });

    test('search + category filter + sort', () {
      final all = [
        mem(1, 'Mera office 10 baje khulta hai', updatedAtMs: 3000),
        mem(
          2,
          'Mujhe chai pasand hai',
          category: 'preference',
          updatedAtMs: 2000,
        ),
        mem(3, 'Office ki chhutti Sunday ko hai', updatedAtMs: 1000),
      ];
      expect(
        MemoryManagerLogic.filterAndSort(all, query: 'office').map((m) => m.id),
        [1, 3],
      );
      expect(
        MemoryManagerLogic.filterAndSort(
          all,
          category: 'preference',
        ).map((m) => m.id),
        [2],
      );
      expect(
        MemoryManagerLogic.filterAndSort(
          all,
          sort: MemorySort.oldest,
        ).map((m) => m.id),
        [1, 2, 3],
      );
    });

    test('stats counts expired/pinned/sensitive', () {
      const now = 100000;
      final stats = MemoryManagerLogic.stats([
        mem(1, 'mera OTP 123456 hai'),
        mem(2, 'normal baat', expiresAtMs: now - 1),
        mem(3, 'pinned baat', pinned: true, createdAtMs: 500),
      ], now);
      expect(stats.total, 3);
      expect(stats.expired, 1);
      expect(stats.pinned, 1);
      expect(stats.sensitive, 1);
      expect(stats.oldestMs, 500);
      expect(stats.approxBytes, greaterThan(0));
    });
  });

  group('sensitive detection', () {
    test('flags OTP/password/card, not ordinary notes', () {
      expect(MemoryManagerLogic.looksSensitive('OTP 482910 hai'), isTrue);
      expect(
        MemoryManagerLogic.looksSensitive('mera password hunter2 hai'),
        isTrue,
      );
      expect(
        MemoryManagerLogic.looksSensitive('card 4111 1111 1111 1111'),
        isTrue,
      );
      expect(
        MemoryManagerLogic.looksSensitive('mera office 10 baje khulta hai'),
        isFalse,
      );
      expect(
        MemoryManagerLogic.looksSensitive('kal 5 baje meeting hai'),
        isFalse,
      );
    });
  });

  group('contradiction detection', () {
    test('same subject, different value = conflict', () {
      final conflicts = MemoryManagerLogic.findConflicts([
        mem(1, 'Mera naam Amit hai'),
        mem(2, 'Mera naam Rahul hai', updatedAtMs: 2000),
        mem(3, 'Mujhe chai pasand hai'),
      ], nowMs: 100000);
      expect(conflicts.length, 1);
      expect(conflicts.first.subject, contains('naam'));
      expect(conflicts.first.memories.map((m) => m.id), containsAll([1, 2]));
    });

    test('city + phone conflicts', () {
      final conflicts = MemoryManagerLogic.findConflicts([
        mem(1, 'Main Delhi mein rehta hoon'),
        mem(2, 'Main Mumbai mein rehta hoon'),
        mem(3, 'Mera number 9876543210 hai'),
        mem(4, 'Mera number 9123456780 hai'),
      ], nowMs: 100000);
      expect(conflicts.length, 2);
    });

    test('same value twice and preferences are not conflicts', () {
      final conflicts = MemoryManagerLogic.findConflicts([
        mem(1, 'Mera naam Amit hai'),
        mem(2, 'Mera naam Amit hai'),
        mem(3, 'Mujhe chai pasand hai'),
        mem(4, 'Mujhe coffee pasand hai'),
        mem(5, 'Kal meeting hai'),
      ], nowMs: 100000);
      expect(conflicts, isEmpty);
    });

    test('expired memories do not create conflicts', () {
      final conflicts = MemoryManagerLogic.findConflicts([
        mem(1, 'Mera naam Amit hai'),
        mem(2, 'Mera naam Rahul hai', expiresAtMs: 500),
      ], nowMs: 100000);
      expect(conflicts, isEmpty);
    });
  });

  group('crypto primitives (known vectors)', () {
    test('SHA-256 of "abc"', () {
      expect(
        hexOf(RoseBackupCrypto.sha256(utf8.encode('abc'))),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
    });

    test('PBKDF2-HMAC-SHA256 vector', () {
      expect(
        hexOf(
          RoseBackupCrypto.pbkdf2Sha256(
            utf8.encode('password'),
            utf8.encode('salt'),
            1,
            32,
          ),
        ),
        '120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b',
      );
    });

    test('ChaCha20-Poly1305 RFC 8439 AEAD vector', () {
      final key = Uint8List.fromList([for (var i = 0; i < 32; i++) 0x80 + i]);
      final nonce = Uint8List.fromList([
        0x07,
        0,
        0,
        0,
        0x40,
        0x41,
        0x42,
        0x43,
        0x44,
        0x45,
        0x46,
        0x47,
      ]);
      final aad = [
        0x50,
        0x51,
        0x52,
        0x53,
        0xc0,
        0xc1,
        0xc2,
        0xc3,
        0xc4,
        0xc5,
        0xc6,
        0xc7,
      ];
      final pt = utf8.encode(
        "Ladies and Gentlemen of the class of '99: If I could offer you "
        'only one tip for the future, sunscreen would be it.',
      );
      final sealed = RoseBackupCrypto.chacha20Poly1305Encrypt(
        key: key,
        nonce: nonce,
        plaintext: pt,
        aad: aad,
      );
      expect(
        hexOf(sealed.ciphertext),
        startsWith('d31a8d34648e60db7b86afbc53ef7ec2a4aded51296e08fea9e2b5'),
      );
      expect(hexOf(sealed.tag), '1ae10b594f09e26a7e902ecbd0600691');
      final opened = RoseBackupCrypto.chacha20Poly1305Decrypt(
        key: key,
        nonce: nonce,
        ciphertext: sealed.ciphertext,
        tag: sealed.tag,
        aad: aad,
      );
      expect(utf8.decode(opened), utf8.decode(pt));
    });
  });

  group('encrypted backup envelope', () {
    test('round-trip equality', () {
      const plain = '{"kind":"rose-backup","memories":[]}';
      final env = RoseBackupCrypto.encryptBackup(
        plain,
        'mera-secret-password',
        iterations: 20000,
      );
      expect(env, contains('rose-encrypted-backup'));
      expect(env, isNot(contains('rose-backup","memories')));
      expect(
        RoseBackupCrypto.decryptBackup(env, 'mera-secret-password'),
        plain,
      );
    });

    test('wrong password rejected with Hinglish error', () {
      final env = RoseBackupCrypto.encryptBackup(
        'secret data',
        'sahi-password',
        iterations: 20000,
      );
      expect(
        () => RoseBackupCrypto.decryptBackup(env, 'galat-password'),
        throwsA(
          isA<RoseBackupException>().having(
            (e) => e.message,
            'message',
            contains('Password galat'),
          ),
        ),
      );
    });

    test('tampered ciphertext rejected', () {
      final env = RoseBackupCrypto.encryptBackup(
        'secret data',
        'sahi-password',
        iterations: 20000,
      );
      final map = jsonDecode(env) as Map<String, dynamic>;
      final ct = base64Decode(map['ciphertext'] as String);
      ct[0] ^= 0xFF;
      map['ciphertext'] = base64Encode(ct);
      expect(
        () => RoseBackupCrypto.decryptBackup(jsonEncode(map), 'sahi-password'),
        throwsA(isA<RoseBackupException>()),
      );
    });

    test('garbage input rejected cleanly', () {
      expect(
        () => RoseBackupCrypto.decryptBackup('ye backup nahi hai', 'x'),
        throwsA(isA<RoseBackupException>()),
      );
    });
  });

  group('backup payload + merge plan', () {
    test('sensitive excluded by default, included on request', () {
      final memories = [
        mem(1, 'mera office 10 baje khulta hai'),
        mem(2, 'mera OTP 123456 hai'),
      ];
      final payload = MemoryManagerLogic.buildBackupPayload(
        memories: memories,
        macros: const [],
        includeSensitive: false,
      );
      expect((payload['memories'] as List).length, 1);
      expect(payload['excludedSensitive'], 1);
      final payload2 = MemoryManagerLogic.buildBackupPayload(
        memories: memories,
        macros: const [],
        includeSensitive: true,
      );
      expect((payload2['memories'] as List).length, 2);
      expect(payload2['excludedSensitive'], 0);
    });

    test('merge skips exact duplicates, counts conflicts', () {
      final existing = [mem(1, 'Mera naam Amit hai')];
      final incoming = [
        mem(0, 'Mera naam Amit hai'),
        mem(0, 'Mera naam Rahul hai'),
        mem(0, 'Nayi baat hai'),
      ];
      final plan = MemoryManagerLogic.planMerge(
        existing: existing,
        incoming: incoming,
        nowMs: 100000,
      );
      expect(plan.duplicates, 1);
      expect(plan.toAdd.length, 2);
      expect(plan.conflictCount, 1);
    });

    test('backup reminder due logic', () {
      const day = 24 * 60 * 60 * 1000;
      expect(
        MemoryManagerLogic.backupReminderDue(
          memoryCount: 5,
          lastBackupMs: null,
          nowMs: 100 * day,
        ),
        isTrue,
      );
      expect(
        MemoryManagerLogic.backupReminderDue(
          memoryCount: 5,
          lastBackupMs: 90 * day,
          nowMs: 100 * day,
        ),
        isFalse,
      );
      expect(
        MemoryManagerLogic.backupReminderDue(
          memoryCount: 5,
          lastBackupMs: 60 * day,
          nowMs: 100 * day,
        ),
        isTrue,
      );
      expect(
        MemoryManagerLogic.backupReminderDue(
          memoryCount: 0,
          lastBackupMs: null,
          nowMs: 100 * day,
        ),
        isFalse,
      );
      expect(
        MemoryManagerLogic.backupReminderDue(
          memoryCount: 5,
          lastBackupMs: null,
          nowMs: 100 * day,
          enabled: false,
        ),
        isFalse,
      );
    });
  });

  group('offline Hinglish memory intents', () {
    test('kya yaad hai tumhe -> list_memories', () {
      final cmd = OfflineHinglishParser.parse('Kya yaad hai tumhe?');
      expect(cmd.intent, OfflineIntent.memoryList);
      expect(cmd.toolName, 'list_memories');
    });

    test('bhool jao -> forget_memory, confirm needed', () {
      final cmd = OfflineHinglishParser.parse('Bhool jao office wali baat');
      expect(cmd.intent, OfflineIntent.memoryForget);
      expect(cmd.toolName, 'forget_memory');
      expect(cmd.toolArgs['query'], contains('office'));
      expect(cmd.needsConfirmation, isTrue);
    });

    test('yaad rakho -> save_memory with fact, not reminder', () {
      final cmd = OfflineHinglishParser.parse(
        'Yaad rakho mera office 10 baje khulta hai',
      );
      expect(cmd.intent, OfflineIntent.memorySave);
      expect(cmd.toolName, 'save_memory');
      expect(cmd.toolArgs['content'], contains('office'));
    });

    test('yaad dilana still a reminder', () {
      final cmd = OfflineHinglishParser.parse(
        'Kal 10 baje yaad dilana meeting hai',
      );
      expect(cmd.intent, OfflineIntent.reminder);
    });
  });

  group('safety tiers', () {
    test('forget_memory is confirm-tier, list_memories is safe', () {
      expect(
        ActionSafety.classify('forget_memory', {'query': 'office'}).tier,
        ActionTier.confirm,
      );
      expect(
        ActionSafety.classify('list_memories', const {}).tier,
        ActionTier.safe,
      );
    });
  });
}
