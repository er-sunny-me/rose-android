/// Credential Locker (Update 9) — Dart-side metadata + helpers.
///
/// SECURITY INVARIANT: this layer never holds a secret. Passwords and
/// TOTP seeds live only in the native vault (CredentialVault.kt),
/// encrypted at rest, and are filled/copied natively. Everything here
/// is metadata: id, title, registered app packages/domains, masked
/// username hint, timestamps. Agent tools return metadata or a boolean
/// "filled" — the model cannot see, log or leak what it never receives.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

class CredentialMeta {
  final String id;
  final String title;
  final List<String> packages;
  final List<String> domains;
  final String usernameHint;

  /// Full username, only present in vault-UI lists (never agent lists).
  final String? username;
  final bool hasPassword;
  final bool hasTotp;
  final String notes;
  final bool trusted;
  final int createdAt;
  final int updatedAt;
  final int lastUsedAt;

  const CredentialMeta({
    required this.id,
    required this.title,
    this.packages = const [],
    this.domains = const [],
    this.usernameHint = '',
    this.username,
    this.hasPassword = false,
    this.hasTotp = false,
    this.notes = '',
    this.trusted = false,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.lastUsedAt = 0,
  });

  factory CredentialMeta.fromMap(Map<dynamic, dynamic> map) {
    List<String> strings(String key) {
      final value = map[key];
      if (value is List) {
        return value
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
      }
      if (value is String && value.isNotEmpty) return [value];
      return const [];
    }
    int asInt(String key) => (map[key] as num?)?.toInt() ?? 0;
    return CredentialMeta(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      packages: strings('packages'),
      domains: strings('domains'),
      usernameHint: map['usernameHint']?.toString() ?? '',
      username: map['username']?.toString(),
      hasPassword: map['hasPassword'] == true,
      hasTotp: map['hasTotp'] == true,
      notes: map['notes']?.toString() ?? '',
      trusted: map['trusted'] == true,
      createdAt: asInt('createdAt'),
      updatedAt: asInt('updatedAt'),
      lastUsedAt: asInt('lastUsedAt'),
    );
  }

  /// Agent-safe JSON: metadata only, username masked, no secret fields.
  Map<String, dynamic> toAgentJson() => {
    'id': id,
    'title': title,
    'packages': packages,
    'domains': domains,
    'usernameHint': usernameHint,
    'hasPassword': hasPassword,
    'hasTotp': hasTotp,
    'trusted': trusted,
  };

  String get targetLabel {
    if (packages.isNotEmpty) return packages.first;
    if (domains.isNotEmpty) return domains.first;
    return 'Koi app/site registered nahi — sirf manual copy';
  }
}

class CredentialLockerLogic {
  static String normalizeDomain(String raw) {
    var d = raw.trim().toLowerCase();
    d = d.replaceFirst(RegExp(r'^https?://'), '');
    d = d.split('/').first.split('?').first.split(':').first;
    return d.replaceFirst(RegExp(r'^www\.'), '');
  }

  /// Exact domain or subdomain of the registered domain. Mirrors the
  /// native anti-phishing check in CredentialVault.
  static bool domainMatches(String registered, String current) {
    final reg = normalizeDomain(registered);
    final cur = normalizeDomain(current);
    if (reg.isEmpty || cur.isEmpty) return false;
    return cur == reg || cur.endsWith('.$reg');
  }

  static bool packageMatches(List<String> registered, String current) {
    if (current.isEmpty) return false;
    return registered.any((p) => p.toLowerCase() == current.toLowerCase());
  }

  static String maskUsername(String username) {
    if (username.isEmpty) return '';
    final at = username.indexOf('@');
    if (at > 1) return '${username[0]}***${username.substring(at)}';
    if (username.length > 2) return '${username.substring(0, 2)}***';
    return '***';
  }

  /// Session lock policy mirror (native enforces; used for UI countdown
  /// and tests).
  static bool sessionExpired({
    required int unlockedUntilMs,
    required int nowMs,
  }) => nowMs > unlockedUntilMs;

  static const int clipboardClearSeconds = 30;
}

// ------------------------------------------------------- password tools

class PasswordGenerator {
  static const _lower = 'abcdefghjkmnpqrstuvwxyz';
  static const _upper = 'ABCDEFGHJKMNPQRSTUVWXYZ';
  static const _digits = '23456789';
  static const _symbols = '!@#\$%^&*()-_=+[]{}<>?';
  static const _syllables = [
    'rose', 'chai', 'mango', 'tiger', 'river', 'moon', 'star', 'kiran',
    'neel', 'sona', 'raja', 'rani', 'veer', 'asha', 'deep', 'jyoti',
    'suraj', 'chand', 'hawa', 'baadal', 'mitti', 'sona', 'heera', 'moti',
  ];

  static String generate({
    int length = 16,
    bool symbols = true,
    bool pronounceable = false,
    Random? random,
  }) {
    final rng = random ?? Random.secure();
    if (pronounceable) {
      final parts = <String>[];
      var total = 0;
      while (total < length - 3) {
        final s = _syllables[rng.nextInt(_syllables.length)];
        parts.add(s);
        total += s.length + 1;
      }
      final number = rng.nextInt(90) + 10;
      final sep = symbols ? '-' : '';
      var out = '${parts.join(sep)}$sep$number';
      if (symbols) out = '$out!';
      // Capitalize first letter for mixed case.
      return out[0].toUpperCase() + out.substring(1);
    }
    final pools = [_lower, _upper, _digits, if (symbols) _symbols];
    final all = pools.join();
    final chars = <String>[
      for (final pool in pools) pool[rng.nextInt(pool.length)],
    ];
    while (chars.length < length) {
      chars.add(all[rng.nextInt(all.length)]);
    }
    chars.shuffle(rng);
    return chars.join();
  }

  /// 0 (bahut kamzor) .. 4 (bahut mazboot).
  static int strengthScore(String password) {
    if (password.isEmpty) return 0;
    var score = 0;
    if (password.length >= 8) score++;
    if (password.length >= 12) score++;
    final classes = [
      RegExp(r'[a-z]'),
      RegExp(r'[A-Z]'),
      RegExp(r'[0-9]'),
      RegExp(r'[^A-Za-z0-9]'),
    ].where((r) => r.hasMatch(password)).length;
    if (classes >= 3) score++;
    if (password.length >= 16 && classes >= 3) score++;
    const common = {'password', '123456', '12345678', 'qwerty', 'india123'};
    if (common.contains(password.toLowerCase()) ||
        RegExp(r'^\d+$').hasMatch(password)) {
      return score > 1 ? 1 : score;
    }
    return score.clamp(0, 4);
  }

  static String strengthLabel(int score) => switch (score) {
    0 => 'Bahut kamzor',
    1 => 'Kamzor',
    2 => 'Theek-thaak',
    3 => 'Mazboot',
    _ => 'Bahut mazboot',
  };
}

// ---------------------------------------------------------------- TOTP
// Production TOTP codes are generated natively in CredentialVault and
// filled/copied without crossing to Dart. This mirror exists so the
// RFC 4226/6238 vectors are unit-tested in Dart; keep both in sync.

class Totp {
  static List<int>? base32Decode(String input) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    final clean = input
        .toUpperCase()
        .replaceAll(' ', '')
        .replaceAll('-', '')
        .replaceAll(RegExp(r'=+$'), '');
    if (clean.isEmpty) return null;
    var buffer = 0;
    var bits = 0;
    final out = <int>[];
    for (final ch in clean.split('')) {
      final v = alphabet.indexOf(ch);
      if (v < 0) return null;
      buffer = (buffer << 5) | v;
      bits += 5;
      if (bits >= 8) {
        out.add((buffer >> (bits - 8)) & 0xFF);
        bits -= 8;
      }
    }
    return out;
  }

  static String? code(String secret, {int? atMs}) {
    final key = base32Decode(secret);
    if (key == null || key.isEmpty) return null;
    var counter = (atMs ?? DateTime.now().millisecondsSinceEpoch) ~/ 30000;
    final msg = Uint8List(8);
    for (var i = 7; i >= 0; i--) {
      msg[i] = counter & 0xFF;
      counter >>= 8;
    }
    final hash = _hmacSha1(key, msg);
    final offset = hash[hash.length - 1] & 0x0F;
    final binary =
        ((hash[offset] & 0x7F) << 24) |
        ((hash[offset + 1] & 0xFF) << 16) |
        ((hash[offset + 2] & 0xFF) << 8) |
        (hash[offset + 3] & 0xFF);
    return (binary % 1000000).toString().padLeft(6, '0');
  }

  static Uint8List _hmacSha1(List<int> key, List<int> message) {
    var k = key;
    if (k.length > 64) k = _sha1(k);
    final padded = Uint8List(64)..setAll(0, k);
    final inner = Uint8List(64 + message.length);
    final outer = Uint8List(64 + 20);
    for (var i = 0; i < 64; i++) {
      inner[i] = padded[i] ^ 0x36;
      outer[i] = padded[i] ^ 0x5C;
    }
    inner.setAll(64, message);
    outer.setAll(64, _sha1(inner));
    return _sha1(outer);
  }

  static Uint8List _sha1(List<int> input) {
    var h0 = 0x67452301, h1 = 0xEFCDAB89, h2 = 0x98BADCFE;
    var h3 = 0x10325476, h4 = 0xC3D2E1F0;
    final bitLen = input.length * 8;
    final padded = <int>[...input, 0x80];
    while (padded.length % 64 != 56) {
      padded.add(0);
    }
    for (var i = 7; i >= 0; i--) {
      padded.add((bitLen >> (8 * i)) & 0xFF);
    }
    int rotl(int x, int n) => ((x << n) | (x >> (32 - n))) & 0xFFFFFFFF;
    final w = List<int>.filled(80, 0);
    for (var chunk = 0; chunk < padded.length; chunk += 64) {
      for (var i = 0; i < 16; i++) {
        final j = chunk + i * 4;
        w[i] =
            (padded[j] << 24) |
            (padded[j + 1] << 16) |
            (padded[j + 2] << 8) |
            padded[j + 3];
      }
      for (var i = 16; i < 80; i++) {
        w[i] = rotl(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
      }
      var a = h0, b = h1, c = h2, d = h3, e = h4;
      for (var i = 0; i < 80; i++) {
        int f, k;
        if (i < 20) {
          f = (b & c) | ((~b) & d);
          k = 0x5A827999;
        } else if (i < 40) {
          f = b ^ c ^ d;
          k = 0x6ED9EBA1;
        } else if (i < 60) {
          f = (b & c) | (b & d) | (c & d);
          k = 0x8F1BBCDC;
        } else {
          f = b ^ c ^ d;
          k = 0xCA62C1D6;
        }
        final temp = (rotl(a, 5) + f + e + k + w[i]) & 0xFFFFFFFF;
        e = d;
        d = c;
        c = rotl(b, 30);
        b = a;
        a = temp;
      }
      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
    }
    final out = Uint8List(20);
    final hs = [h0, h1, h2, h3, h4];
    for (var i = 0; i < 5; i++) {
      out[i * 4] = (hs[i] >> 24) & 0xFF;
      out[i * 4 + 1] = (hs[i] >> 16) & 0xFF;
      out[i * 4 + 2] = (hs[i] >> 8) & 0xFF;
      out[i * 4 + 3] = hs[i] & 0xFF;
    }
    return out;
  }

  /// Test/debug helper only (RFC vectors use ASCII secrets).
  static String codeForAsciiSecret(String ascii, int atMs) {
    const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
    var buffer = 0, bits = 0;
    final encoded = StringBuffer();
    for (final byte in utf8.encode(ascii)) {
      buffer = (buffer << 8) | byte;
      bits += 8;
      while (bits >= 5) {
        encoded.write(alphabet[(buffer >> (bits - 5)) & 31]);
        bits -= 5;
      }
    }
    if (bits > 0) encoded.write(alphabet[(buffer << (5 - bits)) & 31]);
    return code(encoded.toString(), atMs: atMs) ?? '';
  }
}
