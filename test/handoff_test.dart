import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/handoff.dart';
import 'package:rose_agent/services/offline_hinglish.dart';

class FakeActions implements HandoffPhoneActions {
  String clipboard = 'hello pc';
  bool confirmAnswer = true;
  int confirmCalls = 0;
  final Map<String, List<int>> saved = {};
  final List<HandoffFileRecord> offered = [];
  final Map<String, List<int>> offeredBytes = {};
  int ringStarts = 0;
  int ringStops = 0;
  List<int>? snapshotBytes = [1, 2, 3];
  final List<String> notifications = [];

  @override
  Future<String> getClipboardText() async => clipboard;

  @override
  Future<bool> setClipboardText(String text) async {
    clipboard = text;
    return true;
  }

  @override
  Future<String> saveReceivedFile(String safeName, List<int> bytes) async {
    saved[safeName] = bytes;
    return '/tmp/RoseHandoff/$safeName';
  }

  @override
  List<HandoffFileRecord> offeredFiles() => offered;

  @override
  Future<List<int>?> readOfferedFile(HandoffFileRecord record) async =>
      offeredBytes[record.id];

  @override
  Future<void> startRing() async => ringStarts++;

  @override
  Future<void> stopRing() async => ringStops++;

  @override
  Future<List<int>?> captureSnapshot() async => snapshotBytes;

  @override
  Future<void> notify(String title, String body) async =>
      notifications.add(title);

  @override
  Future<bool> confirm(String summary, String detail) async {
    confirmCalls++;
    return confirmAnswer;
  }
}

void main() {
  group('sensitive clipboard detection', () {
    test('normal text is fine', () {
      expect(handoffSensitiveReason('hello pc, kal milte hain'), isNull);
      expect(handoffSensitiveReason('https://example.com/page'), isNull);
      expect(handoffSensitiveReason(''), isNull);
    });

    test('OTP shapes are sensitive', () {
      expect(handoffSensitiveReason('482913'), isNotNull);
      expect(
        handoffSensitiveReason('Your OTP is 482913, do not share'),
        isNotNull,
      );
      expect(handoffSensitiveReason('verification code: 1234'), isNotNull);
    });

    test('password, card, keys are sensitive', () {
      expect(handoffSensitiveReason('password: hunter2'), isNotNull);
      expect(handoffSensitiveReason('UPI PIN 4321'), isNotNull);
      expect(handoffSensitiveReason('4111 1111 1111 1111'), isNotNull);
      expect(
        handoffSensitiveReason('-----BEGIN PRIVATE KEY----- abc'),
        isNotNull,
      );
      expect(handoffSensitiveReason('api_key = xyz123'), isNotNull);
    });
  });

  group('filename safety', () {
    test('path traversal is stripped', () {
      expect(handoffSanitizeFilename('../../etc/passwd'), 'passwd');
      expect(handoffSanitizeFilename(r'C:\Users\x\photo.jpg'), 'photo.jpg');
      expect(handoffSanitizeFilename('..hidden'), 'hidden');
      expect(handoffSanitizeFilename(''), 'rose-file');
      expect(handoffSanitizeFilename('a<b>c:d.txt'), 'a_b_c_d.txt');
    });

    test('executable extensions are blocked', () {
      for (final name in [
        'app.apk',
        'setup.EXE',
        'run.sh',
        'x.ps1',
        'lib.so',
        'a.jar',
      ]) {
        expect(handoffIsBlockedFile(name), isTrue, reason: name);
      }
      for (final name in ['photo.jpg', 'notes.pdf', 'song.mp3', 'a.zip']) {
        expect(handoffIsBlockedFile(name), isFalse, reason: name);
      }
    });
  });

  test('html escaping neutralizes markup', () {
    expect(
      handoffHtmlEscape('<script>alert("x")</script>'),
      '&lt;script&gt;alert(&quot;x&quot;)&lt;/script&gt;',
    );
    final page = handoffWebPage(deviceLabel: '<b>Rose</b>');
    expect(page.contains('<b>Rose</b>'), isFalse);
    expect(page.contains('&lt;b&gt;Rose&lt;/b&gt;'), isTrue);
  });

  group('inbox queue', () {
    test('caps, unread, encode/decode roundtrip', () {
      final inbox = HandoffInbox();
      for (var i = 0; i < 60; i++) {
        inbox.add(
          HandoffInboxItem(
            id: 'i$i',
            text: 'msg $i',
            from: 'pc',
            time: DateTime(2026, 12, 11),
          ),
        );
      }
      expect(inbox.items.length, HandoffInbox.maxItems);
      expect(inbox.items.first.text, 'msg 59');
      expect(inbox.unreadCount, HandoffInbox.maxItems);
      inbox.markAllRead();
      expect(inbox.unreadCount, 0);

      final restored = HandoffInbox()..decodeInto(inbox.encode());
      expect(restored.items.length, inbox.items.length);
      expect(restored.items.first.text, 'msg 59');

      final broken = HandoffInbox()..decodeInto('not json');
      expect(broken.items, isEmpty);
    });

    test('link detection', () {
      expect(handoffLooksLikeLink('https://example.com'), isTrue);
      expect(handoffLooksLikeLink('  http://192.168.1.2/x '), isTrue);
      expect(handoffLooksLikeLink('kal milte hain'), isFalse);
    });
  });

  group('ring state machine', () {
    test('start, extend, stop, auto-stop', () async {
      var starts = 0;
      var stops = 0;
      final ring = HandoffRingController(
        onStart: () async => starts++,
        onStop: () async => stops++,
      );
      await ring.start(duration: const Duration(milliseconds: 60));
      expect(ring.isRinging, isTrue);
      expect(starts, 1);
      // Re-ring extends without stacking a second ringer.
      await ring.start(duration: const Duration(milliseconds: 60));
      expect(starts, 1);
      await Future<void>.delayed(const Duration(milliseconds: 90));
      expect(ring.isRinging, isFalse);
      expect(stops, 1);
      // Stop when idle is a no-op.
      await ring.stop();
      expect(stops, 1);
    });
  });

  group('offline Hinglish handoff intents', () {
    test('PC par bhej do keeps the link intact', () {
      final cmd = OfflineHinglishParser.parse(
        'PC par bhej do https://example.com/watch?v=abc',
      );
      expect(cmd.intent, OfflineIntent.handoffSend);
      expect(cmd.slots['payload'], 'https://example.com/watch?v=abc');
    });

    test('suffix form and note payload', () {
      final cmd = OfflineHinglishParser.parse(
        'kal ki meeting 10 baje hai pc par bhej do',
      );
      expect(cmd.intent, OfflineIntent.handoffSend);
      expect(cmd.slots['payload'], 'kal ki meeting 10 baje hai');
    });

    test('inbox, ring guide, ring stop', () {
      expect(
        OfflineHinglishParser.parse('PC se kya aaya hai').intent,
        OfflineIntent.handoffInbox,
      );
      expect(
        OfflineHinglishParser.parse('phone bajao').intent,
        OfflineIntent.handoffRingGuide,
      );
      expect(
        OfflineHinglishParser.parse('bajna band karo').intent,
        OfflineIntent.handoffRingStop,
      );
    });
  });

  group('handoff server (loopback, fake phone)', () {
    late FakeActions actions;
    late HandoffInbox phoneInbox;
    late HandoffInbox pcInbox;
    late HandoffServer server;
    late HttpClient client;
    var trusted = false;
    var ringAllowed = true;
    const token = 'rose_test_token';

    Future<(int, Object?)> call(
      String method,
      String path, {
      Object? jsonBody,
      List<int>? rawBody,
      Map<String, String>? headers,
      bool auth = true,
    }) async {
      final req = await client.openUrl(
        method,
        Uri.parse('http://127.0.0.1:${server.port}$path'),
      );
      if (auth) req.headers.set('authorization', 'Bearer $token');
      headers?.forEach(req.headers.set);
      if (jsonBody != null) {
        req.headers.contentType = ContentType.json;
        req.write(jsonEncode(jsonBody));
      } else if (rawBody != null) {
        req.add(rawBody);
      }
      final resp = await req.close();
      final bytes = await resp.fold<List<int>>(
        <int>[],
        (acc, chunk) => acc..addAll(chunk),
      );
      Object? decoded;
      try {
        decoded = jsonDecode(utf8.decode(bytes));
      } catch (_) {
        decoded = bytes;
      }
      return (resp.statusCode, decoded);
    }

    setUp(() async {
      actions = FakeActions();
      phoneInbox = HandoffInbox();
      pcInbox = HandoffInbox();
      trusted = false;
      ringAllowed = true;
      server = HandoffServer(
        actions: actions,
        tokenProvider: () => token,
        clipboardTrusted: () => trusted,
        ringAllowed: () => ringAllowed,
        phoneInbox: phoneInbox,
        pcInbox: pcInbox,
        maxFileBytes: 1024,
        maxClipboardBytes: 64,
      );
      await server.start(port: 0, autoOff: const Duration(minutes: 5));
      client = HttpClient();
    });

    tearDown(() async {
      client.close(force: true);
      await server.stop();
    });

    test('web page needs no token, API does', () async {
      final (pageStatus, page) = await call('GET', '/handoff', auth: false);
      expect(pageStatus, 200);
      expect(utf8.decode(page as List<int>), contains('Phone ↔ PC'));

      final (status, _) = await call('GET', '/handoff/status', auth: false);
      expect(status, 401);
      final (badStatus, _) = await call(
        'GET',
        '/handoff/status',
        headers: {'authorization': 'Bearer wrong'},
        auth: false,
      );
      expect(badStatus, 401);
      final (okStatus, body) = await call('GET', '/handoff/status');
      expect(okStatus, 200);
      expect((body as Map)['ok'], isTrue);
    });

    test('clipboard read confirms unless trusted; sensitive always', () async {
      // Untrusted: confirm asked, allowed.
      var (status, body) = await call('GET', '/handoff/clipboard');
      expect(status, 200);
      expect((body as Map)['text'], 'hello pc');
      expect(actions.confirmCalls, 1);

      // Deny blocks.
      actions.confirmAnswer = false;
      (status, _) = await call('GET', '/handoff/clipboard');
      expect(status, 403);

      // Trusted + normal text: no confirm.
      actions.confirmAnswer = true;
      trusted = true;
      final before = actions.confirmCalls;
      (status, _) = await call('GET', '/handoff/clipboard');
      expect(status, 200);
      expect(actions.confirmCalls, before);

      // Trusted + OTP clipboard: confirm still asked.
      actions.clipboard = '482913';
      actions.confirmAnswer = false;
      (status, _) = await call('GET', '/handoff/clipboard');
      expect(status, 403);
      expect(actions.confirmCalls, before + 1);
    });

    test('clipboard write sets phone clipboard, size capped', () async {
      final (status, _) = await call(
        'POST',
        '/handoff/clipboard',
        jsonBody: {'text': 'pc se aaya'},
      );
      expect(status, 200);
      expect(actions.clipboard, 'pc se aaya');
      expect(actions.notifications, isNotEmpty);

      final (bigStatus, _) = await call(
        'POST',
        '/handoff/clipboard',
        jsonBody: {'text': 'x' * 200},
      );
      expect(bigStatus, 413);
    });

    test('file upload: blocked ext refused, safe file saved, cap', () async {
      var (status, _) = await call(
        'POST',
        '/handoff/file',
        rawBody: [1, 2, 3],
        headers: {'x-filename': 'evil.apk'},
      );
      expect(status, 415);
      expect(actions.saved, isEmpty);

      (status, _) = await call(
        'POST',
        '/handoff/file',
        rawBody: [9, 8, 7],
        headers: {'x-filename': Uri.encodeComponent('../photo.jpg')},
      );
      expect(status, 200);
      expect(actions.saved['photo.jpg'], [9, 8, 7]);
      expect(server.receivedFiles.single.name, 'photo.jpg');

      (status, _) = await call(
        'POST',
        '/handoff/file',
        rawBody: List.filled(2048, 1),
        headers: {'x-filename': 'big.bin'},
      );
      expect(status, 413);
    });

    test('offered file download: bearer + one-time token single use', () async {
      final record = HandoffFileRecord(
        id: 'file_1',
        name: 'notes.txt',
        sizeBytes: 3,
        path: '/tmp/notes.txt',
        direction: 'offered',
        time: DateTime.now(),
        expiresAt: DateTime.now().add(const Duration(minutes: 30)),
      );
      actions.offered.add(record);
      actions.offeredBytes['file_1'] = [65, 66, 67];

      var (status, body) = await call('GET', '/handoff/files');
      expect(status, 200);
      expect(((body as Map)['offered'] as List).length, 1);

      (status, body) = await call('GET', '/handoff/file/file_1');
      expect(status, 200);
      expect(body, [65, 66, 67]);

      final oneTime = server.mintDownloadToken('file_1');
      (status, body) = await call(
        'GET',
        '/handoff/file/file_1?t=$oneTime',
        auth: false,
      );
      expect(status, 200);
      // Second use of the same link is refused.
      (status, _) = await call(
        'GET',
        '/handoff/file/file_1?t=$oneTime',
        auth: false,
      );
      expect(status, 401);
    });

    test('inbox both ways', () async {
      var (status, _) = await call(
        'POST',
        '/handoff/inbox',
        jsonBody: {'text': 'https://example.com/video'},
      );
      expect(status, 200);
      expect(phoneInbox.items.single.isLink, isTrue);

      pcInbox.add(
        HandoffInboxItem(
          id: 'x1',
          text: 'phone se note',
          from: 'phone',
          time: DateTime.now(),
        ),
      );
      final (getStatus, body) = await call('GET', '/handoff/inbox');
      expect(getStatus, 200);
      expect(((body as Map)['items'] as List).single['text'], 'phone se note');
      expect(pcInbox.unreadCount, 0);
    });

    test('ring respects toggle and stops', () async {
      ringAllowed = false;
      var (status, _) = await call('POST', '/handoff/ring', jsonBody: {});
      expect(status, 403);
      expect(actions.ringStarts, 0);

      ringAllowed = true;
      (status, _) = await call('POST', '/handoff/ring', jsonBody: {});
      expect(status, 200);
      expect(actions.ringStarts, 1);
      expect(server.ring.isRinging, isTrue);

      (status, _) = await call('POST', '/handoff/ring/stop', jsonBody: {});
      expect(status, 200);
      expect(server.ring.isRinging, isFalse);
      expect(actions.ringStops, 1);
    });

    test('snapshot always confirms', () async {
      actions.confirmAnswer = false;
      var (status, _) = await call('POST', '/handoff/snapshot', jsonBody: {});
      expect(status, 403);
      expect(actions.confirmCalls, 1);

      actions.confirmAnswer = true;
      final (okStatus, body) = await call(
        'POST',
        '/handoff/snapshot',
        jsonBody: {},
      );
      expect(okStatus, 200);
      expect(body, [1, 2, 3]);
      expect(actions.confirmCalls, 2);
    });
  });
}
