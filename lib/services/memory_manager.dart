/// Memory Manager + encrypted backup (Update 6).
///
/// Pure Dart logic behind the "Rose ki Yaadein" screen:
/// - [RoseMemory] model over the existing SQLite vector-memory rows
///   (category/content/tags/importance + new expiry/pin/source columns).
/// - Expiry filtering, sensitive-memory flagging (OTP/password patterns)
///   and conservative contradiction detection (same subject, different
///   value) — conflicts are surfaced for the user to resolve, never
///   auto-deleted.
/// - Password-encrypted backup envelope: PBKDF2-HMAC-SHA256 key
///   derivation + ChaCha20-Poly1305 AEAD (RFC 8439), implemented here
///   in pure Dart so no new dependency is needed. The backup contains
///   memories + macros only — never API keys, tokens or passwords —
///   and the backup password itself is never stored anywhere.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

// ---------------------------------------------------------------------------
// Memory model
// ---------------------------------------------------------------------------

class RoseMemory {
  final int id;
  final String content;
  final String category;
  final String tags;
  final int importance;
  final int createdAtMs;
  final int updatedAtMs;

  /// Null = never expires.
  final int? expiresAtMs;
  final bool pinned;

  /// Where the memory came from: 'voice', 'manual', 'auto', 'import', ...
  final String source;

  const RoseMemory({
    required this.id,
    required this.content,
    this.category = 'fact',
    this.tags = '',
    this.importance = 3,
    this.createdAtMs = 0,
    this.updatedAtMs = 0,
    this.expiresAtMs,
    this.pinned = false,
    this.source = '',
  });

  factory RoseMemory.fromMap(Map<String, dynamic> map) {
    int asInt(Object? v, [int fallback = 0]) =>
        v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? fallback;
    final exp = map['expiresAt'];
    return RoseMemory(
      id: asInt(map['id']),
      content: map['content']?.toString() ?? '',
      category: map['category']?.toString() ?? 'fact',
      tags: map['tags']?.toString() ?? '',
      importance: asInt(map['importance'], 3),
      createdAtMs: asInt(map['createdAt']),
      updatedAtMs: asInt(map['updatedAt'], asInt(map['createdAt'])),
      expiresAtMs: exp is num && exp > 0 ? exp.toInt() : null,
      pinned: map['pinned'] == true || map['pinned'] == 1,
      source: map['source']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toBackupJson() => {
    'content': content,
    'category': category,
    'tags': tags,
    'importance': importance,
    'createdAt': createdAtMs,
    'updatedAt': updatedAtMs,
    'expiresAt': expiresAtMs,
    'pinned': pinned,
    'source': source,
  };

  factory RoseMemory.fromBackupJson(Map<String, dynamic> map) =>
      RoseMemory.fromMap(map);

  bool isExpiredAt(int nowMs) => expiresAtMs != null && expiresAtMs! <= nowMs;

  /// OTP / password / PIN / card-like content. Flagged in the UI and
  /// excluded from backups by default.
  bool get isSensitive => MemoryManagerLogic.looksSensitive(content);

  RoseMemory copyWith({
    String? content,
    String? category,
    String? tags,
    int? importance,
    int? expiresAtMs,
    bool clearExpiry = false,
    bool? pinned,
  }) {
    return RoseMemory(
      id: id,
      content: content ?? this.content,
      category: category ?? this.category,
      tags: tags ?? this.tags,
      importance: importance ?? this.importance,
      createdAtMs: createdAtMs,
      updatedAtMs: updatedAtMs,
      expiresAtMs: clearExpiry ? null : (expiresAtMs ?? this.expiresAtMs),
      pinned: pinned ?? this.pinned,
      source: source,
    );
  }
}

enum MemorySort { recent, oldest, importance }

class MemoryStats {
  final int total;
  final int expired;
  final int pinned;
  final int sensitive;
  final int approxBytes;
  final int? oldestMs;
  final int? newestMs;

  const MemoryStats({
    required this.total,
    required this.expired,
    required this.pinned,
    required this.sensitive,
    required this.approxBytes,
    required this.oldestMs,
    required this.newestMs,
  });
}

/// One subject ("mera naam", "my city", ...) with two or more different
/// values saved. The user picks which memory to keep.
class MemoryConflict {
  final String subject;
  final List<RoseMemory> memories;

  const MemoryConflict({required this.subject, required this.memories});
}

class MemoryManagerLogic {
  static final RegExp _sensitiveRe = RegExp(
    r'\b(otp|one[- ]time password|password|passwd|pwd|pin|cvv|upi pin|atm pin|'
    r'secret code|verification code)\b',
    caseSensitive: false,
  );
  static final RegExp _cardRe = RegExp(r'\b(?:\d[ -]?){13,19}\b');
  static final RegExp _otpDigitsRe = RegExp(
    r'\b(otp|code)\b[^0-9]{0,12}\d{4,8}\b',
    caseSensitive: false,
  );

  static bool looksSensitive(String content) {
    if (_otpDigitsRe.hasMatch(content)) return true;
    if (_cardRe.hasMatch(content)) {
      // Long digit runs only count when they look card-like (13-19 digits).
      final digits = content.replaceAll(RegExp(r'\D'), '');
      if (digits.length >= 13) return true;
    }
    return _sensitiveRe.hasMatch(content);
  }

  /// Memories Rose may recall: expired ones are always excluded.
  static List<RoseMemory> recallable(List<RoseMemory> all, int nowMs) =>
      all.where((m) => !m.isExpiredAt(nowMs)).toList();

  static List<RoseMemory> filterAndSort(
    List<RoseMemory> all, {
    String query = '',
    String? category,
    MemorySort sort = MemorySort.recent,
    bool pinnedFirst = true,
  }) {
    final q = query.trim().toLowerCase();
    var out = all.where((m) {
      if (category != null && category.isNotEmpty && m.category != category) {
        return false;
      }
      if (q.isEmpty) return true;
      return m.content.toLowerCase().contains(q) ||
          m.tags.toLowerCase().contains(q) ||
          m.category.toLowerCase().contains(q);
    }).toList();
    out.sort((a, b) {
      if (pinnedFirst && a.pinned != b.pinned) return a.pinned ? -1 : 1;
      return switch (sort) {
        MemorySort.recent => b.updatedAtMs.compareTo(a.updatedAtMs),
        MemorySort.oldest => a.createdAtMs.compareTo(b.createdAtMs),
        MemorySort.importance =>
          b.importance.compareTo(a.importance) != 0
              ? b.importance.compareTo(a.importance)
              : b.updatedAtMs.compareTo(a.updatedAtMs),
      };
    });
    return out;
  }

  static MemoryStats stats(List<RoseMemory> all, int nowMs) {
    var bytes = 0;
    int? oldest;
    int? newest;
    for (final m in all) {
      bytes +=
          utf8.encode(m.content).length +
          utf8.encode(m.tags).length +
          256 * 8; // local vector, approx
      if (m.createdAtMs > 0) {
        if (oldest == null || m.createdAtMs < oldest) oldest = m.createdAtMs;
        if (newest == null || m.createdAtMs > newest) newest = m.createdAtMs;
      }
    }
    return MemoryStats(
      total: all.length,
      expired: all.where((m) => m.isExpiredAt(nowMs)).length,
      pinned: all.where((m) => m.pinned).length,
      sensitive: all.where((m) => m.isSensitive).length,
      approxBytes: bytes,
      oldestMs: oldest,
      newestMs: newest,
    );
  }

  // ---- Contradiction detection (conservative) --------------------------

  /// Subject patterns: (subject label, regex with the value in group 1).
  /// Only clear "mera X hai Y" / "my X is Y" style facts count, so
  /// ordinary notes never collide.
  static final List<(String, RegExp)> _subjectPatterns = [
    (
      'naam (name)',
      RegExp(
        r'(?:mera naam|my name is|naam hai|name is)\s+([a-zA-Z\u0900-\u097F][\w\u0900-\u097F ]{0,30}?)(?:\s+hai|\s+hoon|\.|,|$)',
        caseSensitive: false,
      ),
    ),
    (
      'sheher (city)',
      RegExp(
        r'(?:main|mein|i live in|i am from|mera sheher|my city is|sheher hai)\s+(?:in\s+|mein\s+|me\s+)?([a-zA-Z][a-zA-Z ]{1,25}?)(?:\s+mein|\s+me|\s+hai|\s+rehta|\s+rehti|\.|,|$)',
        caseSensitive: false,
      ),
    ),
    (
      'phone number',
      RegExp(
        r'(?:mera number|mera phone|my number is|my phone is|phone number hai|mobile number hai)\s*[:\-]?\s*(\+?\d[\d ]{7,14}\d)',
        caseSensitive: false,
      ),
    ),
    (
      'umar (age)',
      RegExp(
        r'(?:meri umar|meri age|my age is|i am)\s+(\d{1,3})\s*(?:saal|years?|yrs?|hai)?',
        caseSensitive: false,
      ),
    ),
    (
      'kaam (work)',
      RegExp(
        r'(?:main|i am a|i am an|mera kaam|my job is|i work as)\s+(?:ek\s+|a\s+|an\s+)?([a-zA-Z][a-zA-Z ]{2,30}?)(?:\s+hoon|\s+hai|\.|,|$)',
        caseSensitive: false,
      ),
    ),
  ];

  static final RegExp _preferenceRe = RegExp(
    r'(?:mujhe|mera favourite|mera favorite|my favourite|my favorite|i love|i like)\s+([a-zA-Z][a-zA-Z ]{1,25}?)(?:\s+pasand|\s+hai|\.|,|$)',
    caseSensitive: false,
  );

  static String _normValue(String v) =>
      v.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  /// Returns conflicts among non-expired memories. Two memories conflict
  /// only when the same subject pattern extracts different values.
  /// Preference likes ("mujhe chai pasand hai" + "mujhe coffee pasand
  /// hai") are NOT contradictions and are intentionally ignored.
  static List<MemoryConflict> findConflicts(
    List<RoseMemory> all, {
    int? nowMs,
  }) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final live = recallable(all, now);
    final bySubject = <String, Map<String, List<RoseMemory>>>{};
    for (final m in live) {
      for (final (subject, re) in _subjectPatterns) {
        final match = re.firstMatch(m.content);
        if (match == null) continue;
        final value = _normValue(match.group(1) ?? '');
        if (value.isEmpty || value.length < 2) continue;
        // "i am" also matches ages; the age pattern requires digits, and
        // the work pattern requires letters, so they don't cross-fire.
        bySubject
            .putIfAbsent(subject, () => {})
            .putIfAbsent(value, () => [])
            .add(m);
        break; // one subject per memory keeps this conservative
      }
    }
    final conflicts = <MemoryConflict>[];
    bySubject.forEach((subject, values) {
      if (values.length < 2) return;
      final mems = values.values.expand((l) => l).toList()
        ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
      conflicts.add(MemoryConflict(subject: subject, memories: mems));
    });
    return conflicts;
  }

  /// True when [content] reads like a preference (used to keep likes out
  /// of contradiction handling and for tests).
  static bool isPreference(String content) => _preferenceRe.hasMatch(content);

  // ---- Backup payload ---------------------------------------------------

  static const int backupVersion = 1;

  /// Build the plaintext backup payload. Sensitive memories are excluded
  /// unless [includeSensitive] is explicitly true. Macros are plain
  /// JSON maps (RoseMacro.toJson). No secrets ever enter this payload:
  /// callers must not pass settings/keys here.
  static Map<String, dynamic> buildBackupPayload({
    required List<RoseMemory> memories,
    required List<Map<String, dynamic>> macros,
    required bool includeSensitive,
    int? nowMs,
  }) {
    final kept = memories
        .where((m) => includeSensitive || !m.isSensitive)
        .map((m) => m.toBackupJson())
        .toList();
    return {
      'app': 'rose-android',
      'kind': 'rose-backup',
      'version': backupVersion,
      'exportedAt': nowMs ?? DateTime.now().millisecondsSinceEpoch,
      'memories': kept,
      'macros': macros,
      'excludedSensitive': memories.length - kept.length,
    };
  }

  static String dedupeKey(RoseMemory m) =>
      '${m.category}|${_normValue(m.content)}';

  /// Plan a merge import: which incoming memories are new, which are
  /// exact duplicates, and which would create a contradiction with an
  /// existing memory (still imported on merge — the Conflicts section
  /// lets the user resolve; nothing is silently dropped except exact
  /// duplicates).
  static ({List<RoseMemory> toAdd, int duplicates, int conflictCount})
  planMerge({
    required List<RoseMemory> existing,
    required List<RoseMemory> incoming,
    int? nowMs,
  }) {
    final seen = existing.map(dedupeKey).toSet();
    final toAdd = <RoseMemory>[];
    var duplicates = 0;
    for (final m in incoming) {
      if (!seen.add(dedupeKey(m))) {
        duplicates++;
      } else {
        toAdd.add(m);
      }
    }
    final conflicts = findConflicts([...existing, ...toAdd], nowMs: nowMs);
    return (
      toAdd: toAdd,
      duplicates: duplicates,
      conflictCount: conflicts.length,
    );
  }

  /// Monthly backup nudge for the Morning Brief.
  static bool backupReminderDue({
    required int memoryCount,
    required int? lastBackupMs,
    required int nowMs,
    bool enabled = true,
  }) {
    if (!enabled || memoryCount <= 0) return false;
    if (lastBackupMs == null) return true;
    return nowMs - lastBackupMs > 30 * 24 * 60 * 60 * 1000;
  }

  static const String backupReminderLine =
      'Ek chhoti si baat — aapki yaadon ka backup 30 din se purana hai. '
      'Rose ki Yaadein screen se encrypted backup bana lo, phone badlo '
      'to yaadein saath chalengi.';
}

// ---------------------------------------------------------------------------
// Crypto: SHA-256 + HMAC + PBKDF2 + ChaCha20-Poly1305 (pure Dart)
// ---------------------------------------------------------------------------

class RoseBackupCrypto {
  static const int defaultIterations = 310000;
  static const String envelopeKind = 'rose-encrypted-backup';

  /// Encrypt [plaintext] (UTF-8 JSON) with [password].
  /// Returns a versioned JSON envelope string safe to share as text/file.
  static String encryptBackup(
    String plaintext,
    String password, {
    int iterations = defaultIterations,
    Random? random,
  }) {
    if (password.isEmpty) {
      throw const RoseBackupException('Backup password khaali nahi ho sakta.');
    }
    final rng = random ?? Random.secure();
    Uint8List randBytes(int n) =>
        Uint8List.fromList(List.generate(n, (_) => rng.nextInt(256)));
    final salt = randBytes(16);
    final nonce = randBytes(12);
    final key = pbkdf2Sha256(utf8.encode(password), salt, iterations, 32);
    final header = {
      'kind': envelopeKind,
      'version': 1,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': iterations,
      'cipher': 'ChaCha20-Poly1305',
      'salt': base64Encode(salt),
      'nonce': base64Encode(nonce),
    };
    final aad = utf8.encode(jsonEncode(header));
    final sealed = chacha20Poly1305Encrypt(
      key: key,
      nonce: nonce,
      plaintext: utf8.encode(plaintext),
      aad: aad,
    );
    return const JsonEncoder.withIndent('  ').convert({
      ...header,
      'ciphertext': base64Encode(sealed.ciphertext),
      'tag': base64Encode(sealed.tag),
    });
  }

  /// Decrypt an envelope produced by [encryptBackup].
  /// Throws [RoseBackupException] with a Hinglish message on wrong
  /// password, tampering or malformed input — never partial output.
  static String decryptBackup(String envelopeJson, String password) {
    final Map<String, dynamic> env;
    try {
      final decoded = jsonDecode(envelopeJson.trim());
      if (decoded is! Map) throw const FormatException('not an object');
      env = Map<String, dynamic>.from(decoded);
    } catch (_) {
      throw const RoseBackupException(
        'Ye backup file sahi nahi lag rahi — pura encrypted text paste karo.',
      );
    }
    if (env['kind'] != envelopeKind || env['version'] != 1) {
      throw const RoseBackupException(
        'Ye Rose ka encrypted backup nahi hai (ya purana version hai).',
      );
    }
    try {
      final iterations = (env['iterations'] as num).toInt();
      if (iterations < 10000 || iterations > 5000000) {
        throw const RoseBackupException('Backup ke KDF settings ajeeb hain.');
      }
      final salt = base64Decode(env['salt'] as String);
      final nonce = base64Decode(env['nonce'] as String);
      final ciphertext = base64Decode(env['ciphertext'] as String);
      final tag = base64Decode(env['tag'] as String);
      final header = {
        'kind': envelopeKind,
        'version': 1,
        'kdf': 'PBKDF2-HMAC-SHA256',
        'iterations': iterations,
        'cipher': 'ChaCha20-Poly1305',
        'salt': env['salt'],
        'nonce': env['nonce'],
      };
      final key = pbkdf2Sha256(utf8.encode(password), salt, iterations, 32);
      final plain = chacha20Poly1305Decrypt(
        key: key,
        nonce: nonce,
        ciphertext: ciphertext,
        tag: tag,
        aad: utf8.encode(jsonEncode(header)),
      );
      return utf8.decode(plain);
    } on RoseBackupException catch (e) {
      if (e.message == 'auth-failed') {
        throw const RoseBackupException(
          'Password galat hai ya backup file kharab ho gayi hai — '
          'kuch import nahi hua.',
        );
      }
      rethrow;
    } catch (_) {
      throw const RoseBackupException(
        'Password galat hai ya backup file kharab ho gayi hai — '
        'kuch import nahi hua.',
      );
    }
  }

  // ---- SHA-256 ----------------------------------------------------------

  static const List<int> _k = [
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ];

  static int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xFFFFFFFF;

  static Uint8List sha256(List<int> data) {
    var h = <int>[
      0x6a09e667,
      0xbb67ae85,
      0x3c6ef372,
      0xa54ff53a,
      0x510e527f,
      0x9b05688c,
      0x1f83d9ab,
      0x5be0cd19,
    ];
    final bitLen = data.length * 8;
    final padded = BytesBuilder()
      ..add(data)
      ..addByte(0x80);
    while (padded.length % 64 != 56) {
      padded.addByte(0);
    }
    final lenBytes = ByteData(8)..setUint64(0, bitLen);
    padded.add(lenBytes.buffer.asUint8List());
    final msg = padded.toBytes();
    final w = List<int>.filled(64, 0);
    for (var chunk = 0; chunk < msg.length; chunk += 64) {
      for (var i = 0; i < 16; i++) {
        final o = chunk + i * 4;
        w[i] =
            (msg[o] << 24) |
            (msg[o + 1] << 16) |
            (msg[o + 2] << 8) |
            msg[o + 3];
      }
      for (var i = 16; i < 64; i++) {
        final s0 =
            _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
      }
      var (a, b, c, d, e, f, g, hh) = (
        h[0],
        h[1],
        h[2],
        h[3],
        h[4],
        h[5],
        h[6],
        h[7],
      );
      for (var i = 0; i < 64; i++) {
        final s1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ ((~e & 0xFFFFFFFF) & g);
        final t1 = (hh + s1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
        final s0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final t2 = (s0 + maj) & 0xFFFFFFFF;
        hh = g;
        g = f;
        f = e;
        e = (d + t1) & 0xFFFFFFFF;
        d = c;
        c = b;
        b = a;
        a = (t1 + t2) & 0xFFFFFFFF;
      }
      h = [
        (h[0] + a) & 0xFFFFFFFF,
        (h[1] + b) & 0xFFFFFFFF,
        (h[2] + c) & 0xFFFFFFFF,
        (h[3] + d) & 0xFFFFFFFF,
        (h[4] + e) & 0xFFFFFFFF,
        (h[5] + f) & 0xFFFFFFFF,
        (h[6] + g) & 0xFFFFFFFF,
        (h[7] + hh) & 0xFFFFFFFF,
      ];
    }
    final out = ByteData(32);
    for (var i = 0; i < 8; i++) {
      out.setUint32(i * 4, h[i]);
    }
    return out.buffer.asUint8List();
  }

  static Uint8List hmacSha256(List<int> key, List<int> data) {
    var k = key.length > 64 ? sha256(key) : Uint8List.fromList(key);
    if (k.length < 64) {
      k = Uint8List.fromList([...k, ...List.filled(64 - k.length, 0)]);
    }
    final inner = sha256([...k.map((b) => b ^ 0x36), ...data]);
    return sha256([...k.map((b) => b ^ 0x5c), ...inner]);
  }

  static Uint8List pbkdf2Sha256(
    List<int> password,
    List<int> salt,
    int iterations,
    int keyLength,
  ) {
    final out = BytesBuilder();
    var block = 1;
    while (out.length < keyLength) {
      var u = hmacSha256(password, [
        ...salt,
        (block >> 24) & 0xFF,
        (block >> 16) & 0xFF,
        (block >> 8) & 0xFF,
        block & 0xFF,
      ]);
      final t = Uint8List.fromList(u);
      for (var i = 1; i < iterations; i++) {
        u = hmacSha256(password, u);
        for (var j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      out.add(t);
      block++;
    }
    return Uint8List.fromList(out.toBytes().sublist(0, keyLength));
  }

  // ---- ChaCha20-Poly1305 (RFC 8439 AEAD) --------------------------------

  static int _rotl32(int x, int n) => ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF;

  static void _quarterRound(List<int> s, int a, int b, int c, int d) {
    s[a] = (s[a] + s[b]) & 0xFFFFFFFF;
    s[d] = _rotl32(s[d] ^ s[a], 16);
    s[c] = (s[c] + s[d]) & 0xFFFFFFFF;
    s[b] = _rotl32(s[b] ^ s[c], 12);
    s[a] = (s[a] + s[b]) & 0xFFFFFFFF;
    s[d] = _rotl32(s[d] ^ s[a], 8);
    s[c] = (s[c] + s[d]) & 0xFFFFFFFF;
    s[b] = _rotl32(s[b] ^ s[c], 7);
  }

  static Uint8List _chachaBlock(Uint8List key, Uint8List nonce, int counter) {
    int le32(List<int> b, int o) =>
        b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
    final constants = utf8.encode('expand 32-byte k');
    final state = <int>[
      for (var i = 0; i < 4; i++) le32(constants, i * 4),
      for (var i = 0; i < 8; i++) le32(key, i * 4),
      counter,
      for (var i = 0; i < 3; i++) le32(nonce, i * 4),
    ];
    final working = List<int>.of(state);
    for (var round = 0; round < 10; round++) {
      _quarterRound(working, 0, 4, 8, 12);
      _quarterRound(working, 1, 5, 9, 13);
      _quarterRound(working, 2, 6, 10, 14);
      _quarterRound(working, 3, 7, 11, 15);
      _quarterRound(working, 0, 5, 10, 15);
      _quarterRound(working, 1, 6, 11, 12);
      _quarterRound(working, 2, 7, 8, 13);
      _quarterRound(working, 3, 4, 9, 14);
    }
    final out = ByteData(64);
    for (var i = 0; i < 16; i++) {
      out.setUint32(i * 4, (working[i] + state[i]) & 0xFFFFFFFF, Endian.little);
    }
    return out.buffer.asUint8List();
  }

  static Uint8List _chacha20Xor(
    Uint8List key,
    Uint8List nonce,
    int initialCounter,
    List<int> data,
  ) {
    final out = Uint8List(data.length);
    var counter = initialCounter;
    var offset = 0;
    while (offset < data.length) {
      final keystream = _chachaBlock(key, nonce, counter++);
      final take = min(64, data.length - offset);
      for (var i = 0; i < take; i++) {
        out[offset + i] = data[offset + i] ^ keystream[i];
      }
      offset += take;
    }
    return out;
  }

  static Uint8List _poly1305Mac(Uint8List key32, List<int> data) {
    BigInt leToBigInt(List<int> bytes) {
      var v = BigInt.zero;
      for (var i = bytes.length - 1; i >= 0; i--) {
        v = (v << 8) | BigInt.from(bytes[i]);
      }
      return v;
    }

    final rBytes = Uint8List.fromList(key32.sublist(0, 16));
    // clamp r
    rBytes[3] &= 15;
    rBytes[7] &= 15;
    rBytes[11] &= 15;
    rBytes[15] &= 15;
    rBytes[4] &= 252;
    rBytes[8] &= 252;
    rBytes[12] &= 252;
    final r = leToBigInt(rBytes);
    final s = leToBigInt(key32.sublist(16, 32));
    final p = (BigInt.one << 130) - BigInt.from(5);
    var acc = BigInt.zero;
    for (var offset = 0; offset < data.length; offset += 16) {
      final end = min(offset + 16, data.length);
      final block = data.sublist(offset, end);
      final n = leToBigInt(block) + (BigInt.one << (8 * block.length));
      acc = ((acc + n) * r) % p;
    }
    final tag = (acc + s) % (BigInt.one << 128);
    final out = Uint8List(16);
    var v = tag;
    for (var i = 0; i < 16; i++) {
      out[i] = (v & BigInt.from(0xFF)).toInt();
      v >>= 8;
    }
    return out;
  }

  static Uint8List _pad16(List<int> data) =>
      data.length % 16 == 0 ? Uint8List(0) : Uint8List(16 - (data.length % 16));

  static Uint8List _le64(int v) {
    final bd = ByteData(8)..setUint64(0, v, Endian.little);
    return bd.buffer.asUint8List();
  }

  static ({Uint8List ciphertext, Uint8List tag}) chacha20Poly1305Encrypt({
    required Uint8List key,
    required Uint8List nonce,
    required List<int> plaintext,
    List<int> aad = const [],
  }) {
    final polyKey = Uint8List.fromList(
      _chachaBlock(key, nonce, 0).sublist(0, 32),
    );
    final ciphertext = _chacha20Xor(key, nonce, 1, plaintext);
    final macData = <int>[
      ...aad,
      ..._pad16(aad),
      ...ciphertext,
      ..._pad16(ciphertext),
      ..._le64(aad.length),
      ..._le64(ciphertext.length),
    ];
    final tag = _poly1305Mac(polyKey, macData);
    return (ciphertext: ciphertext, tag: tag);
  }

  static Uint8List chacha20Poly1305Decrypt({
    required Uint8List key,
    required Uint8List nonce,
    required Uint8List ciphertext,
    required Uint8List tag,
    List<int> aad = const [],
  }) {
    final polyKey = Uint8List.fromList(
      _chachaBlock(key, nonce, 0).sublist(0, 32),
    );
    final macData = <int>[
      ...aad,
      ..._pad16(aad),
      ...ciphertext,
      ..._pad16(ciphertext),
      ..._le64(aad.length),
      ..._le64(ciphertext.length),
    ];
    final expected = _poly1305Mac(polyKey, macData);
    var diff = expected.length ^ tag.length;
    for (var i = 0; i < min(expected.length, tag.length); i++) {
      diff |= expected[i] ^ tag[i];
    }
    if (diff != 0) {
      throw const RoseBackupException('auth-failed');
    }
    return _chacha20Xor(key, nonce, 1, ciphertext);
  }
}

class RoseBackupException implements Exception {
  final String message;
  const RoseBackupException(this.message);

  @override
  String toString() => message;
}
