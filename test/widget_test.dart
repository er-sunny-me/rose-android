import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rose_agent/main.dart';
import 'package:rose_agent/models/agent_models.dart';
import 'package:rose_agent/services/agent_tools.dart';
import 'package:rose_agent/services/device_bridge.dart';
import 'package:rose_agent/services/inception_client.dart';
import 'package:rose_agent/services/research_service.dart';
import 'package:rose_agent/services/vision_helper.dart';

class FakeDeviceBridge extends DeviceBridge {
  final List<String> calls = [];

  bool failFirstTapOnce = false;
  bool allowBiometric = true;

  @override
  Future<Map<String, dynamic>> authenticateBiometric(String reason) async {
    calls.add('biometric:$reason');
    return allowBiometric
        ? {'ok': true, 'authenticated': true}
        : {'ok': false, 'error': 'Cancelled by user'};
  }

  @override
  Future<Map<String, dynamic>> tapElement({
    String? elementId,
    String? query,
    bool longPress = false,
  }) async {
    calls.add('tapElement:${query ?? elementId}');
    if (failFirstTapOnce) {
      failFirstTapOnce = false;
      return {'ok': false, 'error': 'Element blocked by dialog'};
    }
    return {'ok': true, 'tapped': query ?? elementId};
  }

  @override
  Future<Map<String, dynamic>> getScreenState({bool includeAll = false}) async {
    calls.add('getScreenState');
    return {
      'ok': true,
      'packageName': 'com.whatsapp',
      'elementCount': 1,
      'elements': [
        {'id': 'e1', 'text': 'Chats', 'clickable': true}
      ]
    };
  }

  @override
  Future<Map<String, dynamic>> captureScreenshot({
    int maxWidth = 720,
    int quality = 60,
  }) async {
    calls.add('captureScreenshot');
    return {'ok': true, 'base64': 'FAKE_JPEG_B64', 'mimeType': 'image/jpeg'};
  }

  @override
  Future<Map<String, dynamic>> setFlashlight(bool enabled) async {
    calls.add('setFlashlight:$enabled');
    return {'ok': true, 'flashlight': enabled};
  }

  @override
  Future<Map<String, dynamic>> openApp(String app) async {
    calls.add('openApp:$app');
    return {'ok': true, 'appName': app, 'launchedPackage': 'com.example.$app'};
  }
}

void main() {
  test('AgentSettings serializes and deserializes cleanly', () {
    const original = AgentSettings(
      apiKey: 'AIzaTest123',
      modelId: 'gemini-4-live',
      voiceName: 'Charon',
      languageMode: 'Hindi',
      sendScreenshots: false,
      showFloatingOverlay: true,
      speakerphone: false,
      confirmSensitiveActions: true,
    );
    final raw =
        '{"apiKey":"${original.apiKey}","modelId":"${original.modelId}","voiceName":"${original.voiceName}","languageMode":"${original.languageMode}","sendScreenshots":${original.sendScreenshots},"showFloatingOverlay":${original.showFloatingOverlay},"speakerphone":${original.speakerphone},"confirmSensitiveActions":${original.confirmSensitiveActions}}';
    final parsed = AgentSettings.fromJsonString(raw);
    expect(parsed.apiKey, original.apiKey);
    expect(parsed.modelId, original.modelId);
    expect(parsed.voiceName, original.voiceName);
    expect(parsed.languageMode, original.languageMode);
    expect(parsed.sendScreenshots, false);
    expect(parsed.speakerphone, false);
    expect(const AgentSettings().inceptionModelId, 'mercury-3');
    expect(const AgentSettings().mercuryAutoNotifications, true);
    expect(const AgentSettings().mercuryAutoMemory, true);
    expect(const AgentSettings().mercurySilentUnlock, true);
    expect(const AgentSettings().mercuryPopupRecovery, true);
    expect(const AgentSettings().biometricUpiGate, true);
    expect(const AgentSettings().captureActionTimeline, true);
    expect(const AgentSettings().pcBridgeUrl, '');
    expect(const AgentSettings().wakeWordEnabled, true);
    expect(const AgentSettings().wakeWordThreshold, closeTo(0.40, 0.001));
    expect(const AgentSettings().mercuryReasoningEffort, 'high');
    expect(const AgentSettings().tavilyApiKey, '');
  });

  test('AgentSettings scrubs secrets in toPublicJson and restores with withSecrets', () {
    const original = AgentSettings(
      apiKey: 'gem-secret',
      inceptionApiKey: 'inc-secret',
      tavilyApiKey: 'tav-secret',
      pcBridgeToken: 'bridge-secret',
      pcBridgeUrl: 'http://192.168.1.20:8765',
    );
    final pub = original.toPublicJson();
    expect(pub['apiKey'], '');
    expect(pub['inceptionApiKey'], '');
    expect(pub['tavilyApiKey'], '');
    expect(pub['pcBridgeToken'], '');
    expect(pub['pcBridgeUrl'], 'http://192.168.1.20:8765');

    final restored = AgentSettings(pcBridgeUrl: pub['pcBridgeUrl'] as String)
        .withSecrets(original.extractSecrets());
    expect(restored.apiKey, 'gem-secret');
    expect(restored.inceptionApiKey, 'inc-secret');
    expect(restored.tavilyApiKey, 'tav-secret');
    expect(restored.pcBridgeToken, 'bridge-secret');
  });

  test('PcBridgeClient restricts plaintext HTTP to local/LAN hosts', () {
    expect(
      PcBridgeClient.isAllowedBridgeUri(Uri.parse('http://192.168.1.10:8765')),
      true,
    );
    expect(
      PcBridgeClient.isAllowedBridgeUri(Uri.parse('http://10.0.0.5:8765')),
      true,
    );
    expect(
      PcBridgeClient.isAllowedBridgeUri(Uri.parse('http://localhost:8765')),
      true,
    );
    expect(
      PcBridgeClient.isAllowedBridgeUri(Uri.parse('https://rose.example.com')),
      true,
    );
    expect(
      PcBridgeClient.isAllowedBridgeUri(Uri.parse('http://example.com')),
      false,
    );
  });

  test('InceptionClient converts tools to OpenAI lowercase schema', () {
    final tools = InceptionClient.convertToolsToOpenAi(AgentTools.functionDeclarations);
    expect(tools.length, greaterThanOrEqualTo(40));
    final toolNames = tools.map((t) => (t['function'] as Map)['name']).toSet();
    expect(toolNames.contains('delegate_background_task'), false);
    expect(toolNames.contains('recover_screen_popup'), false);
    for (final t in tools) {
      expect(t['type'], 'function');
      final fn = t['function'] as Map<String, dynamic>;
      final params = fn['parameters'] as Map<String, dynamic>;
      expect(params['type'], 'object');
    }
  });

  test('AgentTools declares unique valid tool names', () {
    final decls = AgentTools.functionDeclarations;
    expect(decls.length, greaterThanOrEqualTo(44));
    final names = decls.map((d) => d['name'] as String).toList();
    expect(names.toSet().length, names.length);
    expect(
      names,
      containsAll([
        'get_screen_state',
        'tap_element',
        'type_text',
        'open_app',
        'set_flashlight',
        'save_memory',
        'search_memory',
        'create_reminder_or_cron',
        'wake_screen',
        'toggle_wifi',
        'toggle_mobile_data',
        'force_stop_app',
        'run_adb_shell',
        'control_camera_vision',
        'delegate_background_task',
        'recover_screen_popup',
        'analyze_screen_with_vision',
        'create_smart_routine',
        'list_smart_routines',
        'get_app_usage_stats',
        'send_pc_command',
        'run_daily_digest',
        'web_search',
        'fetch_webpage',
      ]),
    );

    expect(ResearchService.webSearch(query: ''), completion(containsPair('ok', false)));
    expect(
      ResearchService.fetchWebpage(url: 'not-a-url'),
      completion(containsPair('ok', false)),
    );
  });

  test('ToolExecutor enforces biometric gate on UPI/banking targets', () async {
    final fake = FakeDeviceBridge()..allowBiometric = false;
    final confirmations = <String>[];
    final executor = ToolExecutor(
      bridge: fake,
      shouldSendScreenshots: () => false,
      sendVideoFrame: (_) async {},
      shouldEnforceBiometricUpi: () => true,
      // Opening a banking/UPI app is confirm-tier under the safety
      // tiers; approve the confirm card so the biometric gate (the
      // subject of this test) is what decides the outcome.
      onConfirmAction: (decision) async {
        confirmations.add(decision.toolName);
        return true;
      },
    );
    final blocked = await executor.execute('open_app', {'app': 'GPay'});
    expect(blocked['ok'], false);
    expect(blocked['blockedByBiometric'], true);

    fake.allowBiometric = true;
    final allowed = await executor.execute('open_app', {'app': 'GPay'});
    expect(allowed['ok'], true);
    expect(confirmations, ['open_app', 'open_app']);
  });

  test('ToolExecutor routes tools, delegates, and auto-recovers popups', () async {
    final fake = FakeDeviceBridge()..failFirstTapOnce = true;
    final frames = <String>[];
    final delegated = <String>[];
    final recovered = <String>[];
    final confirmations = <String>[];
    final executor = ToolExecutor(
      bridge: fake,
      shouldSendScreenshots: () => true,
      sendVideoFrame: (b64) async => frames.add(b64),
      // Tapping "Send" is confirm-tier under the safety tiers; approve
      // the confirm card so routing/popup recovery can proceed.
      onConfirmAction: (decision) async {
        confirmations.add(decision.toolName);
        return true;
      },
      onDelegateBackground: (instr, announce) async {
        delegated.add('$instr:$announce');
        return {'ok': true, 'delegated': true};
      },
      onRecoverPopup: (reason) async {
        recovered.add(reason);
        return {'ok': true, 'recovered': true};
      },
    );

    final screenRes = await executor.execute('get_screen_state', {'includeScreenshot': true});
    expect(screenRes['ok'], true);
    expect(frames, ['FAKE_JPEG_B64']);

    final tapRes = await executor.execute('tap_element', {'query': 'Send'});
    expect(tapRes['ok'], true);
    expect(tapRes['popupRecovered'], true);
    expect(recovered.length, 1);
    expect(confirmations, ['tap_element']);

    final delRes = await executor.execute(
      'delegate_background_task',
      {'instruction': 'Open Settings', 'announceResult': true},
    );
    expect(delRes['delegated'], true);
    expect(delegated, ['Open Settings:true']);

    final torchRes = await executor.execute('set_flashlight', {'enabled': true});
    expect(torchRes['ok'], true);
    expect(torchRes['flashlight'], true);

    final appRes = await executor.execute('open_app', {'app': 'WhatsApp'});
    expect(appRes['ok'], true);
    expect(fake.calls, contains('openApp:WhatsApp'));
    expect(frames.length, 3);

    bool stopCalled = false;
    final stopExecutor = ToolExecutor(
      bridge: fake,
      shouldSendScreenshots: () => false,
      sendVideoFrame: (_) async {},
      onStopVoiceSession: (full, farewell) async {
        stopCalled = true;
        return {'ok': true, 'stopping': true, 'fullShutdown': full};
      },
    );
    final stopRes = await stopExecutor.execute('stop_voice_session', {'farewell': true});
    expect(stopRes['ok'], true);
    expect(stopRes['stopping'], true);
    expect(stopCalled, true);
  });

  testWidgets('RoseAgentApp renders tabs cleanly', (WidgetTester tester) async {
    await tester.pumpWidget(const RoseAgentApp());
    await tester.pump();
    // Final home: text + voice only, no bottom nav / cards.
    expect(find.text('Rose'), findsOneWidget);
    expect(find.text("Hello, I'm Rose"), findsOneWidget);
    expect(find.text('Voice Agent'), findsNothing);
    expect(find.text('Morning Brief'), findsNothing);

    // Gear opens Settings; glass bottom nav appears on other tabs.
    await tester.tap(find.byIcon(Icons.settings_outlined));
    await tester.pump();
    expect(find.text('Gemini Live Configuration'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.psychology_rounded));
    await tester.pump();
    expect(find.text('Memory & Cron Engine'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.shield_outlined));
    await tester.pump();
    expect(find.text('Device Control Setup'), findsOneWidget);
  });

  testWidgets('Home has no overflow on a small screen with large fonts',
      (WidgetTester tester) async {
    // Regression test for the yellow "BOTTOM OVERFLOWED" stripes: the home
    // cards used to sit in a fixed Column. Everything between the header
    // pill and composer must scroll instead.
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    await tester.pumpWidget(const RoseAgentApp());
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Rose'), findsOneWidget);

    expect(find.text("Hello, I'm Rose"), findsOneWidget);

    // "+" sheet holds every feature; scroll it to the bottom.
    await tester.tap(find.byIcon(Icons.add_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(tester.takeException(), isNull);
    expect(find.text('Morning Brief'), findsOneWidget);
    for (var i = 0;
        i < 12 && find.text('Credential Locker').evaluate().isEmpty;
        i++) {
      await tester.drag(find.byType(ListView).first, const Offset(0, -350));
      await tester.pump();
    }
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.text('Credential Locker'), findsOneWidget);

    // Composer stays pinned at the bottom of home.
    expect(find.byType(TextField), findsOneWidget);
  });
}
