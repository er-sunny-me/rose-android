/// Phone ↔ PC handoff (Update 7).
///
/// A small LAN-only HTTP server, OFF by default and independently
/// toggleable from the MCP server (Update 5), so the user can move
/// things between phone and PC on the same Wi-Fi:
///
/// - clipboard both ways (phone→PC read is confirm-gated unless the
///   user marked clipboard trusted; OTP/password-like clipboard always
///   asks, even when trusted)
/// - file drop PC→phone (size cap, executable extensions refused,
///   never auto-opened) and phone→PC (user picks the file on the
///   phone; PC downloads with a one-time, expiring link token)
/// - continue-on-PC inbox (link/text both ways)
/// - find-my-phone ring (token + ring toggle; loud alarm-stream ring
///   so a lost phone can be found — that is the point)
/// - camera snapshot (single photo, on-phone confirm EVERY time,
///   even in Full Access; never background/silent capture)
///
/// Same transport safety as MCP: bearer token on every data request
/// (constant-time compare), private-IP sources only, rate limit,
/// auto-off timer, transfer log. Plain HTTP on the LAN — the UI warns
/// about cleartext exactly like the MCP screen does.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'mcp.dart';

// ---------------------------------------------------------------------------
// Caps + pure safety helpers (unit-tested)
// ---------------------------------------------------------------------------

const int handoffMaxClipboardBytes = 64 * 1024;
const int handoffMaxFileBytes = 50 * 1024 * 1024;
const int handoffMaxInboxTextBytes = 16 * 1024;
const int handoffDefaultPort = 8766;

/// Extensions that must never land on the phone from the LAN. Refused
/// outright (not quarantined): Rose is not a malware scanner.
const Set<String> handoffBlockedExtensions = {
  'apk',
  'aab',
  'xapk',
  'exe',
  'msi',
  'bat',
  'cmd',
  'com',
  'scr',
  'ps1',
  'sh',
  'bash',
  'zsh',
  'jar',
  'dex',
  'so',
  'dll',
  'dmg',
  'pkg',
  'deb',
  'rpm',
  'appimage',
  'vbs',
  'js',
  'jse',
  'wsf',
  'hta',
  'reg',
  'lnk',
  'scf',
  'gadget',
  'cpl',
  'inf',
  'ins',
  'isp',
  'lib',
  'mde',
  'msc',
  'msp',
  'nsh',
  'pif',
  'sct',
  'shb',
  'sys',
  'vb',
  'vbe',
  'vxd',
  'wsc',
  'ws',
  'wsh',
};

String handoffExtensionOf(String name) {
  final base = name.split(RegExp(r'[/\\]')).last;
  final dot = base.lastIndexOf('.');
  if (dot <= 0 || dot == base.length - 1) return '';
  return base.substring(dot + 1).toLowerCase();
}

bool handoffIsBlockedFile(String name) =>
    handoffBlockedExtensions.contains(handoffExtensionOf(name));

/// Make a PC-supplied filename safe to write inside the handoff
/// folder: strip any path, control chars and leading dots, cap the
/// length, never return empty or a dotfile.
String handoffSanitizeFilename(String raw) {
  var name = raw.trim();
  // Drop directory components from either OS.
  name = name.split(RegExp(r'[/\\]')).last;
  // Control chars + Windows-reserved chars.
  name = name.replaceAll(RegExp(r'[\x00-\x1f\x7f<>:"|?*]'), '_');
  // Leading dots/spaces (hidden files, ".." tricks).
  name = name.replaceFirst(RegExp(r'^[\s.]+'), '');
  name = name.trim();
  if (name.isEmpty) name = 'rose-file';
  if (name.length > 120) {
    final ext = handoffExtensionOf(name);
    final keep = ext.isEmpty ? 120 : 120 - ext.length - 1;
    name = ext.isEmpty
        ? name.substring(0, 120)
        : '${name.substring(0, keep)}.$ext';
  }
  return name;
}

/// Why this clipboard text looks sensitive, or null. Sensitive
/// clipboard needs an on-phone confirm before it leaves the phone,
/// even when clipboard-trusted is ON.
String? handoffSensitiveReason(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final lower = t.toLowerCase();
  if (lower.contains('-----begin') && lower.contains('private key')) {
    return 'private key jaisa text';
  }
  if (RegExp(r'\b(password|passwd|pwd|passcode|upi\s*pin|atm\s*pin|mpin)\b')
      .hasMatch(lower)) {
    return 'password/PIN wala text';
  }
  if (RegExp(r'\b(otp|one[- ]time (code|password)|verification code)\b')
      .hasMatch(lower)) {
    return 'OTP/code wala text';
  }
  // Standalone 4–8 digit code (typical OTP shape).
  if (RegExp(r'^\d{4,8}$').hasMatch(t)) return 'OTP jaisa number';
  // Card-number shape: 13–19 digits, optionally spaced/dashed.
  final digitsOnly = t.replaceAll(RegExp(r'[\s-]'), '');
  if (RegExp(r'^\d{13,19}$').hasMatch(digitsOnly)) {
    return 'card number jaisa number';
  }
  if (RegExp(
    r'\b(api[_-]?key|secret[_-]?key|access[_-]?token|bearer\s+[a-z0-9._-]{16,})\b',
  ).hasMatch(lower)) {
    return 'API key/token jaisa text';
  }
  return null;
}

String handoffHtmlEscape(String raw) => raw
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');

bool handoffLooksLikeLink(String text) {
  final t = text.trim().toLowerCase();
  return t.startsWith('http://') || t.startsWith('https://');
}

String handoffGenerateToken([Random? random]) {
  final rng = random ?? Random.secure();
  final bytes = List<int>.generate(24, (_) => rng.nextInt(256));
  return 'rose_${base64UrlEncode(bytes).replaceAll('=', '')}';
}

// ---------------------------------------------------------------------------
// Inbox + file records
// ---------------------------------------------------------------------------

class HandoffInboxItem {
  final String id;
  final String text;

  /// 'pc' = PC sent it to the phone, 'phone' = phone sent it to PC.
  final String from;
  final DateTime time;
  final bool read;

  const HandoffInboxItem({
    required this.id,
    required this.text,
    required this.from,
    required this.time,
    this.read = false,
  });

  bool get isLink => handoffLooksLikeLink(text);

  HandoffInboxItem copyWith({bool? read}) => HandoffInboxItem(
    id: id,
    text: text,
    from: from,
    time: time,
    read: read ?? this.read,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'text': text,
    'from': from,
    'time': time.toIso8601String(),
    'read': read,
    'isLink': isLink,
  };

  static HandoffInboxItem? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final text = raw['text']?.toString() ?? '';
    if (id.isEmpty || text.isEmpty) return null;
    return HandoffInboxItem(
      id: id,
      text: text,
      from: raw['from']?.toString() == 'pc' ? 'pc' : 'phone',
      time: DateTime.tryParse(raw['time']?.toString() ?? '') ?? DateTime.now(),
      read: raw['read'] == true,
    );
  }
}

/// Capped newest-first queue for one inbox direction.
class HandoffInbox {
  static const int maxItems = 50;
  final List<HandoffInboxItem> _items = [];

  List<HandoffInboxItem> get items => List.unmodifiable(_items);
  int get unreadCount => _items.where((i) => !i.read).length;

  void add(HandoffInboxItem item) {
    _items.insert(0, item);
    if (_items.length > maxItems) {
      _items.removeRange(maxItems, _items.length);
    }
  }

  void markAllRead() {
    for (var i = 0; i < _items.length; i++) {
      _items[i] = _items[i].copyWith(read: true);
    }
  }

  void clear() => _items.clear();

  String encode() => jsonEncode(_items.map((i) => i.toJson()).toList());

  void decodeInto(String? raw) {
    _items.clear();
    if (raw == null || raw.isEmpty) return;
    try {
      final list = jsonDecode(raw);
      if (list is List) {
        for (final entry in list) {
          final item = HandoffInboxItem.fromJson(entry);
          if (item != null) _items.add(item);
        }
      }
    } catch (_) {
      _items.clear();
    }
    if (_items.length > maxItems) {
      _items.removeRange(maxItems, _items.length);
    }
  }
}

class HandoffFileRecord {
  final String id;
  final String name;
  final int sizeBytes;

  /// Absolute path on the phone (received file, or picked file offered
  /// to the PC). Empty only for records restored without a path.
  final String path;

  /// 'received' (PC→phone) or 'offered' (phone→PC).
  final String direction;
  final DateTime time;

  /// Offered files expire; received files do not.
  final DateTime? expiresAt;

  const HandoffFileRecord({
    required this.id,
    required this.name,
    required this.sizeBytes,
    required this.path,
    required this.direction,
    required this.time,
    this.expiresAt,
  });

  bool get expired => expiresAt != null && DateTime.now().isAfter(expiresAt!);

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'sizeBytes': sizeBytes,
    'path': path,
    'direction': direction,
    'time': time.toIso8601String(),
    'expiresAt': expiresAt?.toIso8601String(),
  };

  Map<String, dynamic> toPublicJson() => {
    'id': id,
    'name': name,
    'sizeBytes': sizeBytes,
    'direction': direction,
    'time': time.toIso8601String(),
    'expiresAt': expiresAt?.toIso8601String(),
  };

  static HandoffFileRecord? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString() ?? '';
    final name = raw['name']?.toString() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    return HandoffFileRecord(
      id: id,
      name: name,
      sizeBytes: (raw['sizeBytes'] as num?)?.toInt() ?? 0,
      path: raw['path']?.toString() ?? '',
      direction: raw['direction']?.toString() == 'offered'
          ? 'offered'
          : 'received',
      time: DateTime.tryParse(raw['time']?.toString() ?? '') ?? DateTime.now(),
      expiresAt: DateTime.tryParse(raw['expiresAt']?.toString() ?? ''),
    );
  }
}

// ---------------------------------------------------------------------------
// Ring state machine (find-my-phone)
// ---------------------------------------------------------------------------

/// Owns the ringing lifecycle: start → (stop | timeout). The actual
/// noise/flash/vibration lives behind callbacks so this is testable.
class HandoffRingController {
  final Future<void> Function() onStart;
  final Future<void> Function() onStop;
  final void Function()? onChanged;

  Timer? _timer;
  DateTime? _endsAt;

  HandoffRingController({
    required this.onStart,
    required this.onStop,
    this.onChanged,
  });

  bool get isRinging => _timer != null;
  DateTime? get endsAt => _endsAt;

  Future<void> start({Duration duration = const Duration(seconds: 30)}) async {
    if (isRinging) {
      // Re-ring extends the window instead of stacking ringers.
      _timer?.cancel();
    } else {
      await onStart();
    }
    _endsAt = DateTime.now().add(duration);
    _timer = Timer(duration, () => unawaited(stop()));
    onChanged?.call();
  }

  Future<void> stop() async {
    if (!isRinging) return;
    _timer?.cancel();
    _timer = null;
    _endsAt = null;
    try {
      await onStop();
    } catch (_) {}
    onChanged?.call();
  }
}

// ---------------------------------------------------------------------------
// Server
// ---------------------------------------------------------------------------

class HandoffLogEntry {
  final DateTime time;
  final String ip;
  final String action;
  final bool allowed;
  final String note;
  const HandoffLogEntry({
    required this.time,
    required this.ip,
    required this.action,
    required this.allowed,
    this.note = '',
  });
}

/// Phone-side effects the server needs. Implemented by the controller
/// with the real device bridge; faked in tests.
abstract class HandoffPhoneActions {
  Future<String> getClipboardText();
  Future<bool> setClipboardText(String text);

  /// Persist an uploaded file; returns its phone path.
  Future<String> saveReceivedFile(String safeName, List<int> bytes);

  /// Files the user picked on the phone to offer to the PC.
  List<HandoffFileRecord> offeredFiles();
  Future<List<int>?> readOfferedFile(HandoffFileRecord record);

  Future<void> startRing();
  Future<void> stopRing();

  /// One JPEG frame, or null when the camera is unavailable. Only
  /// ever called after an on-phone confirm.
  Future<List<int>?> captureSnapshot();

  Future<void> notify(String title, String body);

  /// On-phone confirm card. Must fail closed (false on timeout).
  Future<bool> confirm(String summary, String detail);
}

class HandoffServer {
  final HandoffPhoneActions actions;
  final String Function() tokenProvider;
  final bool Function() clipboardTrusted;
  final bool Function() ringAllowed;

  /// PC→phone items (shown in the app) and phone→PC items (PC polls).
  final HandoffInbox phoneInbox;
  final HandoffInbox pcInbox;

  final void Function(HandoffLogEntry entry)? onLog;
  final void Function()? onAutoOff;

  /// Called after any state change the UI should reflect (inbox, ring,
  /// received file) so the controller can persist + notifyListeners.
  final void Function()? onChanged;

  /// Test overrides for caps (production uses the consts above).
  final int maxFileBytes;
  final int maxClipboardBytes;

  final McpRateLimiter _rateLimiter = McpRateLimiter(maxRequests: 180);
  final Map<String, String> _oneTimeTokens = {}; // token -> fileId
  final List<HandoffFileRecord> receivedFiles = [];

  late final HandoffRingController ring = HandoffRingController(
    onStart: actions.startRing,
    onStop: actions.stopRing,
    onChanged: onChanged,
  );

  HttpServer? _server;
  Timer? _autoOffTimer;
  DateTime? _startedAt;
  DateTime? _autoOffAt;
  int _idCounter = 0;

  HandoffServer({
    required this.actions,
    required this.tokenProvider,
    required this.clipboardTrusted,
    required this.ringAllowed,
    required this.phoneInbox,
    required this.pcInbox,
    this.onLog,
    this.onAutoOff,
    this.onChanged,
    this.maxFileBytes = handoffMaxFileBytes,
    this.maxClipboardBytes = handoffMaxClipboardBytes,
  });

  bool get isRunning => _server != null;
  int? get port => _server?.port;
  DateTime? get startedAt => _startedAt;
  DateTime? get autoOffAt => _autoOffAt;

  String _newId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch}_${++_idCounter}';

  Future<void> start({required int port, required Duration autoOff}) async {
    if (_server != null) return;
    final server = await HttpServer.bind(InternetAddress.anyIPv4, port);
    _server = server;
    _startedAt = DateTime.now();
    _autoOffAt = _startedAt!.add(autoOff);
    _autoOffTimer?.cancel();
    _autoOffTimer = Timer(autoOff, () async {
      await stop();
      onAutoOff?.call();
    });
    server.listen(_handle, onError: (_) {});
  }

  Future<void> stop() async {
    _autoOffTimer?.cancel();
    _autoOffTimer = null;
    await ring.stop();
    final server = _server;
    _server = null;
    _startedAt = null;
    _autoOffAt = null;
    _oneTimeTokens.clear();
    await server?.close(force: true);
  }

  /// Mint a one-time download token for an offered file (UI shows the
  /// link; PC script can also just use the bearer token).
  String mintDownloadToken(String fileId) {
    final token = handoffGenerateToken();
    _oneTimeTokens[token] = fileId;
    return token;
  }

  void _log(String ip, String action, bool allowed, [String note = '']) {
    onLog?.call(
      HandoffLogEntry(
        time: DateTime.now(),
        ip: ip,
        action: action,
        allowed: allowed,
        note: note,
      ),
    );
  }

  Future<void> _sendJson(
    HttpRequest request,
    int status,
    Map<String, dynamic> body,
  ) async {
    request.response.statusCode = status;
    request.response.headers.contentType = ContentType.json;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  bool _authorized(HttpRequest request) {
    final expected = tokenProvider();
    if (expected.isEmpty) return false;
    final auth = request.headers.value('authorization') ?? '';
    var presented = auth.toLowerCase().startsWith('bearer ')
        ? auth.substring(7).trim()
        : '';
    if (presented.isEmpty) {
      presented = request.headers.value('x-rose-token')?.trim() ?? '';
    }
    return presented.isNotEmpty && constantTimeEquals(presented, expected);
  }

  /// Read a request body with a hard cap; null when over the cap.
  Future<List<int>?> _readBody(HttpRequest request, int cap) async {
    final declared = request.contentLength;
    if (declared > cap) return null;
    final bytes = <int>[];
    await for (final chunk in request.timeout(const Duration(seconds: 60))) {
      bytes.addAll(chunk);
      if (bytes.length > cap) return null;
    }
    return bytes;
  }

  Future<void> _handle(HttpRequest request) async {
    final ip = request.connectionInfo?.remoteAddress.address ?? 'unknown';
    final path = request.uri.path;
    try {
      if (!path.startsWith('/handoff')) {
        await _sendJson(request, 404, {'ok': false, 'error': 'not found'});
        return;
      }
      if (!isPrivateIp(ip)) {
        _log(ip, path, false, 'LAN ke bahar ka IP');
        await _sendJson(request, 403, {
          'ok': false,
          'error': 'Sirf ghar ke LAN se allowed hai.',
        });
        return;
      }
      // The web page itself carries no data; it asks for the token in
      // the browser and sends it as a header on every API call.
      if (path == '/handoff' && request.method == 'GET') {
        request.response.statusCode = 200;
        request.response.headers.contentType = ContentType.html;
        request.response.write(handoffWebPage());
        await request.response.close();
        return;
      }

      // One-time file download link (token in query, single use).
      final downloadMatch = RegExp(r'^/handoff/file/([^/]+)$').firstMatch(path);
      final oneTime = request.uri.queryParameters['t'] ?? '';
      final oneTimeOk =
          downloadMatch != null &&
          oneTime.isNotEmpty &&
          _oneTimeTokens[oneTime] == downloadMatch.group(1);

      if (!oneTimeOk && !_authorized(request)) {
        _log(ip, path, false, 'Galat/missing token');
        await _sendJson(request, 401, {
          'ok': false,
          'error': 'Bearer token chahiye.',
        });
        return;
      }
      if (!_rateLimiter.allow(ip)) {
        _log(ip, path, false, 'Rate limit');
        await _sendJson(request, 429, {
          'ok': false,
          'error': 'Bahut zyada requests — thoda ruko.',
        });
        return;
      }

      switch ('${request.method} $path') {
        case 'GET /handoff/status':
          await _sendJson(request, 200, {
            'ok': true,
            'ringing': ring.isRinging,
            'phoneInbox': phoneInbox.items.length,
            'pcInbox': pcInbox.items.length,
            'receivedFiles': receivedFiles.length,
            'offeredFiles': actions.offeredFiles().length,
          });
        case 'GET /handoff/clipboard':
          await _handleClipboardRead(request, ip);
        case 'POST /handoff/clipboard':
          await _handleClipboardWrite(request, ip);
        case 'POST /handoff/file':
          await _handleFileUpload(request, ip);
        case 'GET /handoff/files':
          await _sendJson(request, 200, {
            'ok': true,
            'offered': actions
                .offeredFiles()
                .where((f) => !f.expired)
                .map((f) => f.toPublicJson())
                .toList(),
            'received': receivedFiles.map((f) => f.toPublicJson()).toList(),
          });
        case 'POST /handoff/inbox':
          await _handleInboxPost(request, ip);
        case 'GET /handoff/inbox':
          final items = pcInbox.items.map((i) => i.toJson()).toList();
          pcInbox.markAllRead();
          onChanged?.call();
          _log(ip, 'inbox-read', true, '${items.length} items');
          await _sendJson(request, 200, {'ok': true, 'items': items});
        case 'POST /handoff/ring':
          await _handleRing(request, ip, start: true);
        case 'POST /handoff/ring/stop':
          await _handleRing(request, ip, start: false);
        case 'POST /handoff/snapshot':
          await _handleSnapshot(request, ip);
        default:
          if (downloadMatch != null && request.method == 'GET') {
            await _handleFileDownload(
              request,
              ip,
              downloadMatch.group(1)!,
              oneTimeToken: oneTimeOk ? oneTime : null,
            );
          } else {
            await _sendJson(request, 404, {
              'ok': false,
              'error': 'Ye endpoint nahi hai.',
            });
          }
      }
    } catch (_) {
      try {
        await _sendJson(request, 500, {'ok': false, 'error': 'Internal error'});
      } catch (_) {}
    }
  }

  Future<void> _handleClipboardRead(HttpRequest request, String ip) async {
    final text = await actions.getClipboardText();
    if (utf8.encode(text).length > maxClipboardBytes) {
      _log(ip, 'clipboard-read', false, 'Clipboard bahut bada');
      await _sendJson(request, 413, {
        'ok': false,
        'error': 'Clipboard text bahut bada hai.',
      });
      return;
    }
    final sensitive = handoffSensitiveReason(text);
    if (sensitive != null || !clipboardTrusted()) {
      final allowed = await actions.confirm(
        'PC clipboard maang raha hai',
        sensitive != null
            ? 'Clipboard me $sensitive hai. PC ko bhejun?'
            : 'PC ko phone ka clipboard bhejun? '
                  '(${text.length} characters)',
      );
      if (!allowed) {
        _log(ip, 'clipboard-read', false, 'User ne Deny kiya');
        await _sendJson(request, 403, {
          'ok': false,
          'error': 'Phone par Deny kar diya gaya.',
        });
        return;
      }
    }
    _log(ip, 'clipboard-read', true, '${text.length} chars');
    await _sendJson(request, 200, {'ok': true, 'text': text});
  }

  Future<void> _handleClipboardWrite(HttpRequest request, String ip) async {
    final body = await _readBody(request, maxClipboardBytes + 4096);
    if (body == null) {
      await _sendJson(request, 413, {
        'ok': false,
        'error': 'Clipboard text bahut bada hai.',
      });
      return;
    }
    String text;
    try {
      final decoded = jsonDecode(utf8.decode(body));
      text = decoded is Map ? (decoded['text']?.toString() ?? '') : '';
    } catch (_) {
      text = utf8.decode(body, allowMalformed: true);
    }
    if (utf8.encode(text).length > maxClipboardBytes) {
      await _sendJson(request, 413, {
        'ok': false,
        'error': 'Clipboard text bahut bada hai.',
      });
      return;
    }
    final ok = await actions.setClipboardText(text);
    _log(ip, 'clipboard-write', ok, '${text.length} chars');
    if (ok) {
      await actions.notify(
        'PC se clipboard aaya',
        'Paste karne ke liye ready hai (${text.length} characters).',
      );
      onChanged?.call();
    }
    await _sendJson(request, ok ? 200 : 500, {
      'ok': ok,
      if (!ok) 'error': 'Clipboard set nahi hua.',
    });
  }

  Future<void> _handleFileUpload(HttpRequest request, String ip) async {
    final rawName =
        request.headers.value('x-filename') ??
        request.uri.queryParameters['name'] ??
        'rose-file';
    final decodedName = Uri.decodeComponent(rawName);
    if (handoffIsBlockedFile(decodedName)) {
      _log(ip, 'file-upload', false, 'Blocked extension: $decodedName');
      await _sendJson(request, 415, {
        'ok': false,
        'error':
            'Is type ki file Rose nahi legi (executable/app file blocked hai).',
      });
      return;
    }
    final bytes = await _readBody(request, maxFileBytes);
    if (bytes == null) {
      _log(ip, 'file-upload', false, 'File cap se badi');
      await _sendJson(request, 413, {
        'ok': false,
        'error':
            'File bahut badi hai (max ${maxFileBytes ~/ (1024 * 1024)} MB).',
      });
      return;
    }
    final safeName = handoffSanitizeFilename(decodedName);
    final path = await actions.saveReceivedFile(safeName, bytes);
    final record = HandoffFileRecord(
      id: _newId('file'),
      name: safeName,
      sizeBytes: bytes.length,
      path: path,
      direction: 'received',
      time: DateTime.now(),
    );
    receivedFiles.insert(0, record);
    if (receivedFiles.length > 50) {
      receivedFiles.removeRange(50, receivedFiles.length);
    }
    _log(ip, 'file-upload', true, '$safeName (${bytes.length} bytes)');
    await actions.notify(
      'PC se file aayi: $safeName',
      'Rose ke Phone ↔ PC screen se kholo. File apne aap nahi khulegi.',
    );
    onChanged?.call();
    await _sendJson(request, 200, {'ok': true, 'file': record.toPublicJson()});
  }

  Future<void> _handleFileDownload(
    HttpRequest request,
    String ip,
    String fileId, {
    String? oneTimeToken,
  }) async {
    final record = actions
        .offeredFiles()
        .where((f) => f.id == fileId && !f.expired)
        .firstOrNull;
    if (record == null) {
      await _sendJson(request, 404, {
        'ok': false,
        'error': 'File nahi mili ya expire ho gayi.',
      });
      return;
    }
    final bytes = await actions.readOfferedFile(record);
    if (bytes == null) {
      await _sendJson(request, 404, {
        'ok': false,
        'error': 'File phone par nahi mili.',
      });
      return;
    }
    if (oneTimeToken != null) _oneTimeTokens.remove(oneTimeToken);
    _log(ip, 'file-download', true, record.name);
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType.binary;
    request.response.headers.set(
      'Content-Disposition',
      'attachment; filename="${record.name.replaceAll('"', '')}"',
    );
    request.response.headers.contentLength = bytes.length;
    request.response.add(bytes);
    await request.response.close();
    onChanged?.call();
  }

  Future<void> _handleInboxPost(HttpRequest request, String ip) async {
    final body = await _readBody(request, handoffMaxInboxTextBytes + 4096);
    if (body == null) {
      await _sendJson(request, 413, {
        'ok': false,
        'error': 'Text bahut bada hai.',
      });
      return;
    }
    String text;
    try {
      final decoded = jsonDecode(utf8.decode(body));
      text = decoded is Map ? (decoded['text']?.toString() ?? '') : '';
    } catch (_) {
      text = utf8.decode(body, allowMalformed: true);
    }
    text = text.trim();
    if (text.isEmpty || utf8.encode(text).length > handoffMaxInboxTextBytes) {
      await _sendJson(request, 400, {
        'ok': false,
        'error': 'Text khaali ya bahut bada hai.',
      });
      return;
    }
    final item = HandoffInboxItem(
      id: _newId('inbox'),
      text: text,
      from: 'pc',
      time: DateTime.now(),
    );
    phoneInbox.add(item);
    _log(ip, 'inbox-post', true, item.isLink ? 'link' : 'text');
    await actions.notify(
      item.isLink ? 'PC se link aaya' : 'PC se message aaya',
      text.length > 120 ? '${text.substring(0, 120)}…' : text,
    );
    onChanged?.call();
    await _sendJson(request, 200, {'ok': true, 'item': item.toJson()});
  }

  Future<void> _handleRing(
    HttpRequest request,
    String ip, {
    required bool start,
  }) async {
    if (start && !ringAllowed()) {
      _log(ip, 'ring', false, 'Ring toggle OFF hai');
      await _sendJson(request, 403, {
        'ok': false,
        'error': 'Phone par Find-my-phone ring band hai.',
      });
      return;
    }
    if (start) {
      await ring.start();
      _log(ip, 'ring', true, '30 second');
      await actions.notify(
        'Phone baj raha hai!',
        'PC se find-my-phone chala. Band karne ke liye notification ka '
            'Stop dabao ya Rose kholo.',
      );
    } else {
      await ring.stop();
      _log(ip, 'ring-stop', true);
    }
    onChanged?.call();
    await _sendJson(request, 200, {'ok': true, 'ringing': ring.isRinging});
  }

  Future<void> _handleSnapshot(HttpRequest request, String ip) async {
    // Consent is unconditional: even Full Access never captures silently.
    final allowed = await actions.confirm(
      'PC photo maang raha hai',
      'Ek photo kheench kar PC ko bhejun? Camera sirf is ek photo ke '
          'liye khulega.',
    );
    if (!allowed) {
      _log(ip, 'snapshot', false, 'User ne Deny kiya');
      await _sendJson(request, 403, {
        'ok': false,
        'error': 'Phone par Deny kar diya gaya.',
      });
      return;
    }
    final bytes = await actions.captureSnapshot();
    if (bytes == null || bytes.isEmpty) {
      _log(ip, 'snapshot', false, 'Camera unavailable');
      await _sendJson(request, 501, {
        'ok': false,
        'error': 'Camera se photo nahi mili (permission/busy?).',
      });
      return;
    }
    _log(ip, 'snapshot', true, '${bytes.length} bytes');
    request.response.statusCode = 200;
    request.response.headers.contentType = ContentType('image', 'jpeg');
    request.response.headers.contentLength = bytes.length;
    request.response.add(bytes);
    await request.response.close();
  }
}

// ---------------------------------------------------------------------------
// Built-in web page (no install on PC)
// ---------------------------------------------------------------------------

/// Single self-contained page. It holds no data and no token; the user
/// pastes the token, which stays in sessionStorage and is sent as a
/// header. All dynamic text is inserted via textContent in JS.
String handoffWebPage({String deviceLabel = 'Rose'}) {
  final label = handoffHtmlEscape(deviceLabel);
  return '''
<!DOCTYPE html>
<html lang="hi"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>$label — Phone ↔ PC</title>
<style>
body{font-family:system-ui,sans-serif;background:#0b1020;color:#e8ecf8;margin:0;padding:20px}
.card{background:#131a2b;border:1px solid #283548;border-radius:14px;padding:16px;margin:0 auto 14px;max-width:640px}
h1{font-size:20px;margin:0 0 4px} h2{font-size:15px;margin:0 0 10px}
input,textarea{width:100%;box-sizing:border-box;background:#0b1020;color:#e8ecf8;border:1px solid #283548;border-radius:8px;padding:9px;margin:4px 0}
button{background:#7c5cff;color:#fff;border:0;border-radius:9px;padding:9px 14px;margin:4px 4px 4px 0;cursor:pointer;font-weight:600}
button.alt{background:#283548} .warn{color:#fbbf24;font-size:13px}
#drop{border:2px dashed #3b4a68;border-radius:12px;padding:22px;text-align:center;color:#9fb0cc}
#log{white-space:pre-wrap;font-size:13px;color:#9fb0cc;max-height:160px;overflow:auto}
img{max-width:100%;border-radius:10px;margin-top:8px}
</style></head><body>
<div class="card"><h1>🌹 $label — Phone ↔ PC</h1>
<p class="warn">Sirf apne ghar ke Wi-Fi par use karo. Token kisi ko mat do.</p>
<input id="token" type="password" placeholder="Rose app wala token paste karo">
<button onclick="saveToken()">Token save karo</button>
<button class="alt" onclick="status()">Status check</button></div>

<div class="card"><h2>📋 Clipboard</h2>
<button onclick="clipGet()">Phone ka clipboard lao</button>
<button class="alt" onclick="clipSet()">Neeche wala text phone par bhejo</button>
<textarea id="clip" rows="4" placeholder="Clipboard text yahan aayega / yahan likho"></textarea></div>

<div class="card"><h2>📁 File phone par bhejo</h2>
<div id="drop">File yahan drag-drop karo, ya click karke chuno
<input id="file" type="file" style="display:none"></div>
<button class="alt" onclick="listFiles()">Phone par offered files dekho</button>
<div id="files"></div></div>

<div class="card"><h2>🔗 Link / note phone par bhejo</h2>
<input id="note" placeholder="https://… ya koi note">
<button onclick="sendNote()">Phone par bhejo</button>
<button class="alt" onclick="readInbox()">Phone se aaya hua padho</button>
<div id="inbox"></div></div>

<div class="card"><h2>🔔 Find my phone</h2>
<button onclick="ring(true)">Phone bajao (30 sec)</button>
<button class="alt" onclick="ring(false)">Band karo</button></div>

<div class="card"><h2>📷 Photo (phone par confirm hoga)</h2>
<button onclick="snapshot()">Ek photo maango</button>
<div id="snap"></div></div>

<div class="card"><h2>Log</h2><div id="log"></div></div>
<script>
const \$=id=>document.getElementById(id);
\$('token').value=sessionStorage.getItem('roseToken')||'';
function log(m){\$('log').textContent=new Date().toLocaleTimeString()+' '+m+'\\n'+\$('log').textContent;}
function saveToken(){sessionStorage.setItem('roseToken',\$('token').value.trim());log('Token save ho gaya (sirf is tab me).');}
function headers(extra){return Object.assign({'Authorization':'Bearer '+\$('token').value.trim()},extra||{});}
async function api(path,opts){const r=await fetch(path,Object.assign({headers:headers()},opts||{}));
  if(!r.ok){let e='HTTP '+r.status;try{e=(await r.json()).error||e;}catch(_){}throw new Error(e);}return r;}
async function status(){try{const d=await(await api('/handoff/status')).json();
  log('Connected ✓ ringing='+d.ringing+', inbox phone='+d.phoneInbox+', PC ke liye='+d.pcInbox);}catch(e){log('❌ '+e.message);}}
async function clipGet(){try{const d=await(await api('/handoff/clipboard')).json();
  \$('clip').value=d.text;log('Clipboard mil gaya ('+d.text.length+' chars).');}catch(e){log('❌ '+e.message);}}
async function clipSet(){try{await api('/handoff/clipboard',{method:'POST',
  headers:headers({'Content-Type':'application/json'}),
  body:JSON.stringify({text:\$('clip').value})});log('Phone clipboard set ho gaya ✓');}catch(e){log('❌ '+e.message);}}
async function upload(f){if(!f)return;log('Bhej raha hoon: '+f.name+' …');
  try{await api('/handoff/file',{method:'POST',
    headers:headers({'X-Filename':encodeURIComponent(f.name)}),body:f});
    log('File phone par pahunch gayi ✓ '+f.name);}catch(e){log('❌ '+e.message);}}
const drop=\$('drop'),fileInput=\$('file');
drop.onclick=()=>fileInput.click();
fileInput.onchange=()=>upload(fileInput.files[0]);
drop.ondragover=e=>{e.preventDefault();drop.style.borderColor='#7c5cff';};
drop.ondragleave=()=>drop.style.borderColor='#3b4a68';
drop.ondrop=e=>{e.preventDefault();drop.style.borderColor='#3b4a68';upload(e.dataTransfer.files[0]);};
async function listFiles(){try{const d=await(await api('/handoff/files')).json();
  const box=\$('files');box.textContent='';
  if(!d.offered.length){box.textContent='Phone se koi file offered nahi hai. Rose app se file chuno.';return;}
  d.offered.forEach(f=>{const b=document.createElement('button');b.className='alt';
    b.textContent='⬇ '+f.name+' ('+Math.round(f.sizeBytes/1024)+' KB)';
    b.onclick=async()=>{const r=await api('/handoff/file/'+f.id);
      const a=document.createElement('a');a.href=URL.createObjectURL(await r.blob());
      a.download=f.name;a.click();log('Download ho gayi: '+f.name);};
    box.appendChild(b);});}catch(e){log('❌ '+e.message);}}
async function sendNote(){try{await api('/handoff/inbox',{method:'POST',
  headers:headers({'Content-Type':'application/json'}),
  body:JSON.stringify({text:\$('note').value})});log('Phone par bhej diya ✓');}catch(e){log('❌ '+e.message);}}
async function readInbox(){try{const d=await(await api('/handoff/inbox')).json();
  const box=\$('inbox');box.textContent='';
  if(!d.items.length){box.textContent='Phone se kuch nahi aaya hai.';return;}
  d.items.forEach(i=>{const p=document.createElement('p');p.textContent=i.text;box.appendChild(p);});
  log(d.items.length+' item mile.');}catch(e){log('❌ '+e.message);}}
async function ring(on){try{await api(on?'/handoff/ring':'/handoff/ring/stop',{method:'POST'});
  log(on?'Phone baj raha hai 🔔':'Band kar diya.');}catch(e){log('❌ '+e.message);}}
async function snapshot(){log('Phone par confirm karo…');
  try{const r=await api('/handoff/snapshot',{method:'POST'});
    const img=document.createElement('img');img.src=URL.createObjectURL(await r.blob());
    \$('snap').textContent='';\$('snap').appendChild(img);log('Photo mil gayi 📷');}
  catch(e){log('❌ '+e.message);}}
</script></body></html>''';
}
