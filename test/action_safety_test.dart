import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/action_safety.dart';

void main() {
  group('ActionSafety.classify', () {
    test('reads and reversible actions are safe', () {
      expect(
        ActionSafety.classify('get_screen_state', {}).tier,
        ActionTier.safe,
      );
      expect(
        ActionSafety.classify('set_flashlight', {'enabled': true}).tier,
        ActionTier.safe,
      );
      expect(
        ActionSafety.classify('open_app', {'app': 'WhatsApp'}).tier,
        ActionTier.safe,
      );
      expect(
        ActionSafety.classify('tap_element', {'query': 'Chats'}).tier,
        ActionTier.safe,
      );
    });

    test('sending, calling and deleting always confirm', () {
      final reply = ActionSafety.classify('reply_to_notification', {
        'key': 'k1',
        'replyText': 'Kal milte hain',
      });
      expect(reply.tier, ActionTier.confirm);
      expect(reply.category, SafetyCategory.send);
      expect(reply.summary, contains('Kal milte hain'));
      expect(
        reply.needsConfirmation(const SafetyPreferences()),
        isTrue,
        reason: 'Safe mode asks before sending',
      );

      expect(
        ActionSafety.classify('make_call', {'target': 'Mummy'}).tier,
        ActionTier.confirm,
      );
      expect(
        ActionSafety.classify('compose_message', {
          'channel': 'whatsapp',
          'recipient': 'Rahul',
          'message': 'Hi',
        }).tier,
        ActionTier.confirm,
      );
      expect(
        ActionSafety.classify('delete_memory', {'id': 3}).tier,
        ActionTier.confirm,
      );
      expect(
        ActionSafety.classify('tap_element', {'query': 'Send'}).tier,
        ActionTier.confirm,
      );
      expect(
        ActionSafety.classify('type_text', {
          'text': 'hello',
          'submit': true,
        }).tier,
        ActionTier.confirm,
      );
    });

    test('settings toggles follow mode and category toggle', () {
      final wifi = ActionSafety.classify('toggle_wifi', {'enabled': false});
      expect(wifi.tier, ActionTier.confirm);
      expect(wifi.needsConfirmation(const SafetyPreferences()), isTrue);
      expect(
        wifi.needsConfirmation(
          const SafetyPreferences(mode: SafetyMode.balanced),
        ),
        isTrue,
      );
      expect(
        wifi.needsConfirmation(
          const SafetyPreferences(
            mode: SafetyMode.balanced,
            confirmSettingsChanges: false,
          ),
        ),
        isFalse,
      );
      expect(
        wifi.needsConfirmation(
          const SafetyPreferences(mode: SafetyMode.fullAccess),
        ),
        isFalse,
      );
      expect(wifi.summary, 'Turn Wi-Fi OFF');
    });

    test('safety modes: Safe asks, Full Access does not, blocked stays', () {
      final reply = ActionSafety.classify('reply_to_notification', {
        'key': 'k1',
        'replyText': 'Hi',
      });
      expect(
        reply.needsConfirmation(const SafetyPreferences(mode: SafetyMode.safe)),
        isTrue,
      );
      expect(
        reply.needsConfirmation(
          const SafetyPreferences(
            mode: SafetyMode.balanced,
            confirmSendMessages: false,
          ),
        ),
        isFalse,
        reason: 'Balanced honours the send toggle',
      );
      expect(
        reply.needsConfirmation(
          const SafetyPreferences(mode: SafetyMode.fullAccess),
        ),
        isFalse,
        reason: 'Full Access shows no confirm cards',
      );

      final shell = ActionSafety.classify('run_adb_shell', {
        'command': 'input keyevent 26',
      });
      expect(
        shell.needsConfirmation(
          const SafetyPreferences(mode: SafetyMode.balanced),
        ),
        isTrue,
        reason: 'high-risk actions ask in Balanced regardless of toggles',
      );

      final payment = ActionSafety.classify('tap_element', {
        'query': 'Pay Now',
      });
      expect(payment.isBlocked, isTrue);
      expect(
        payment.needsConfirmation(
          const SafetyPreferences(mode: SafetyMode.fullAccess),
        ),
        isFalse,
        reason: 'blocked is not a confirm card; it never runs',
      );
    });

    test('spoken yes/no parsing for confirm cards', () {
      expect(parseSpokenConfirmation('haan'), isTrue);
      expect(parseSpokenConfirmation('Yes'), isTrue);
      expect(parseSpokenConfirmation('bhej do'), isTrue);
      expect(parseSpokenConfirmation('nahi'), isFalse);
      expect(parseSpokenConfirmation('mat bhejo'), isFalse);
      expect(parseSpokenConfirmation('WhatsApp kholo'), isNull);
      expect(
        parseSpokenConfirmation('haan aur phir YouTube par gaana chalao'),
        isNull,
        reason: 'long commands do not approve an action',
      );
    });

    test('payments, OTP typing and destructive shell are blocked', () {
      expect(
        ActionSafety.classify('tap_element', {'query': 'Pay Now'}).tier,
        ActionTier.blocked,
      );
      expect(
        ActionSafety.classify('tap_element', {'query': 'Send Money'}).tier,
        ActionTier.blocked,
      );
      expect(
        ActionSafety.classify('type_text', {
          'text': '483920',
          'query': 'Enter OTP',
        }).tier,
        ActionTier.blocked,
      );
      expect(
        ActionSafety.classify('type_text', {
          'text': '1234',
        }, currentPackage: 'com.phonepe.app').tier,
        ActionTier.blocked,
      );
      expect(
        ActionSafety.classify('run_adb_shell', {'command': 'rm -rf /'}).tier,
        ActionTier.blocked,
      );
      expect(
        ActionSafety.classify('run_adb_shell', {
          'command': 'pm grant com.example android.permission.CAMERA',
        }).tier,
        ActionTier.blocked,
      );
      expect(
        ActionSafety.classify('send_pc_command', {
          'command': 'shutdown /s',
          'action': 'run_task',
        }).tier,
        ActionTier.blocked,
      );
    });

    test('banking apps confirm and shell/camera always confirm', () {
      expect(
        ActionSafety.classify('open_app', {'app': 'PhonePe'}).tier,
        ActionTier.confirm,
      );
      expect(
        ActionSafety.classify('tap_coordinates', {
          'x': 10,
          'y': 20,
        }, currentPackage: 'com.google.android.apps.nbu.paisa.user').tier,
        ActionTier.confirm,
      );
      final shell = ActionSafety.classify('run_adb_shell', {
        'command': 'input keyevent 26',
      });
      expect(shell.tier, ActionTier.confirm);
      expect(shell.alwaysConfirm, isTrue);
      expect(
        ActionSafety.classify('control_camera_vision', {'enabled': true}).tier,
        ActionTier.confirm,
      );
      expect(
        ActionSafety.classify('control_camera_vision', {'enabled': false}).tier,
        ActionTier.safe,
      );
    });

    test('tap target label drives classification (elementId/coords)', () {
      // "Pay Now" tapped by elementId: blocked even with empty query.
      expect(
        ActionSafety.classify(
          'tap_element',
          {'elementId': 'e5'},
          targetLabel: 'Pay Now',
        ).tier,
        ActionTier.blocked,
      );
      // "Send" tapped by coordinates: confirm.
      expect(
        ActionSafety.classify(
          'tap_coordinates',
          {'x': 500, 'y': 900},
          targetLabel: 'Send',
        ).tier,
        ActionTier.confirm,
      );
      // "Delete" by elementId: confirm.
      expect(
        ActionSafety.classify(
          'tap_element',
          {'elementId': 'e9'},
          targetLabel: 'Delete chat',
        ).tier,
        ActionTier.confirm,
      );
      // Ordinary label stays safe.
      expect(
        ActionSafety.classify(
          'tap_element',
          {'elementId': 'e2'},
          targetLabel: 'Chats',
        ).tier,
        ActionTier.safe,
      );
      // Unresolved elementId with no query: confirm (cannot verify).
      expect(
        ActionSafety.classify(
          'tap_element',
          {'elementId': 'e99'},
          targetResolved: false,
        ).tier,
        ActionTier.confirm,
      );
      // Unresolved but with a benign query: still classified by query.
      expect(
        ActionSafety.classify(
          'tap_element',
          {'elementId': 'e99', 'query': 'Chats'},
          targetResolved: false,
        ).tier,
        ActionTier.safe,
      );
    });

    test('unknown tools are blocked by default', () {
      final decision = ActionSafety.classify('some_future_tool', {});
      expect(decision.tier, ActionTier.blocked);
      expect(decision.isBlocked, isTrue);
    });
  });
}
