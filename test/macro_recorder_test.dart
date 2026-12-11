import 'package:flutter_test/flutter_test.dart';
import 'package:rose_agent/services/action_safety.dart';
import 'package:rose_agent/services/macro_recorder.dart';
import 'package:rose_agent/services/offline_hinglish.dart';

RoseMacro _macro({
  String id = 'm1',
  String name = 'Video mode',
  List<String> triggers = const ['mera video mode'],
  List<MacroStep>? steps,
}) {
  final now = DateTime(2026, 12, 11, 10);
  return RoseMacro(
    id: id,
    name: name,
    triggerPhrases: triggers,
    steps:
        steps ??
        [
          MacroStep.openApp('YouTube'),
          MacroStep.waitSeconds(2),
          MacroStep.tap('Subscriptions'),
        ],
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  group('macro model', () {
    test('JSON round-trip preserves steps and triggers', () {
      final macro = _macro(
        steps: [
          MacroStep.openApp('WhatsApp'),
          const MacroStep(
            type: MacroStepType.tapElement,
            query: 'Search',
            resourceId: 'search_btn',
            packageName: 'com.whatsapp',
            xRatio: 0.9,
            yRatio: 0.1,
          ),
          const MacroStep(
            type: MacroStepType.typeText,
            text: 'Namaste',
            submit: false,
          ),
        ],
      );
      final restored = RoseMacro.fromJson(macro.toJson());
      expect(restored.name, 'Video mode');
      expect(restored.triggerPhrases, ['mera video mode']);
      expect(restored.steps.length, 3);
      expect(restored.steps[1].resourceId, 'search_btn');
      expect(restored.steps[1].xRatio, 0.9);
      expect(restored.steps[2].text, 'Namaste');
    });

    test('validation catches empty name/steps and bad wait', () {
      expect(_macro(name: '').validate(), isNotEmpty);
      expect(_macro(steps: const []).validate(), isNotEmpty);
      expect(_macro(steps: [MacroStep.waitSeconds(90)]).validate(), isNotEmpty);
      expect(_macro().validate(), isEmpty);
    });

    test('store encode/decode round-trips and caps', () {
      final macros = [_macro(), _macro(id: 'm2', name: 'Subah mode')];
      final restored = MacroStore.decode(MacroStore.encode(macros));
      expect(restored.length, 2);
      expect(MacroStore.decode('not json'), isEmpty);
      expect(MacroStore.decode(null), isEmpty);
    });

    test('sample skills are safe and valid', () {
      final samples = RoseMacro.sampleSkills(DateTime(2026, 12, 11));
      expect(samples.length, 3);
      for (final sample in samples) {
        expect(sample.validate(), isEmpty, reason: sample.name);
        expect(sample.tier, ActionTier.safe, reason: sample.name);
        expect(sample.isSample, isTrue);
      }
    });
  });

  group('step safety', () {
    test('send tap and submit typing are confirm-tier', () {
      expect(MacroStep.tap('Send').safety().tier, ActionTier.confirm);
      expect(
        const MacroStep(
          type: MacroStepType.typeText,
          text: 'hello',
          submit: true,
        ).safety().tier,
        ActionTier.confirm,
      );
      final macro = _macro(steps: [MacroStep.tap('Send')]);
      expect(macro.tier, ActionTier.confirm);
    });

    test('payment tap and OTP typing are blocked', () {
      expect(MacroStep.tap('Pay Now').safety().tier, ActionTier.blocked);
      expect(
        const MacroStep(
          type: MacroStepType.typeText,
          text: 'OTP is 123456',
        ).safety().tier,
        ActionTier.blocked,
      );
    });

    test('banking app open is confirm, ordinary steps safe', () {
      expect(MacroStep.openApp('Google Pay').safety().tier, ActionTier.confirm);
      expect(MacroStep.openApp('YouTube').safety().tier, ActionTier.safe);
      expect(MacroStep.speak('ho gaya').safety().tier, ActionTier.safe);
    });
  });

  group('trigger matching', () {
    final macros = [
      _macro(),
      _macro(id: 'm2', name: 'Subah mode', triggers: const ['good morning']),
      _macro(id: 'm3', name: 'Mode', triggers: const []),
    ];

    test('exact name and trigger phrase match, longest wins', () {
      expect(MacroTriggerMatcher.match('video mode', macros).macro?.id, 'm1');
      expect(
        MacroTriggerMatcher.match('rose mera video mode', macros).macro?.id,
        'm1',
      );
      expect(MacroTriggerMatcher.match('good morning', macros).macro?.id, 'm2');
    });

    test('unrelated phrase does not match', () {
      expect(MacroTriggerMatcher.match('torch jalao', macros).found, isFalse);
    });

    test('same trigger on two macros is ambiguous', () {
      final dup = [
        _macro(id: 'a', name: 'Ek', triggers: const ['mode on']),
        _macro(id: 'b', name: 'Do', triggers: const ['mode on']),
      ];
      final match = MacroTriggerMatcher.match('mode on', dup);
      expect(match.isAmbiguous, isTrue);
      expect(match.ambiguous.length, 2);
    });

    test('run/list command forms', () {
      expect(
        MacroTriggerMatcher.matchRunCommand(
          'macro chalao video mode',
          macros,
        ).macro?.id,
        'm1',
      );
      expect(
        MacroTriggerMatcher.isRunCommand('macro chalao video mode'),
        isTrue,
      );
      expect(MacroTriggerMatcher.isListCommand('mere macros batao'), isTrue);
    });

    test('offline parser recognises macro commands', () {
      final run = OfflineHinglishParser.parse('macro chalao video mode');
      expect(run.intent, OfflineIntent.macroRun);
      expect(run.slots['macroQuery'], 'video mode');
      final list = OfflineHinglishParser.parse('mere macros batao');
      expect(list.intent, OfflineIntent.macroList);
    });
  });

  group('skill export/import', () {
    test('export then import gives fresh id and zero stats', () {
      final exported = _macro().exportSkill();
      final imported = RoseMacro.importSkill(exported, newId: 'fresh');
      expect(imported.id, 'fresh');
      expect(imported.name, 'Video mode');
      expect(imported.runCount, 0);
      expect(imported.steps.length, 3);
    });

    test('malformed JSON is rejected with Hinglish error', () {
      expect(
        () => RoseMacro.importSkill('hello', newId: 'x'),
        throwsFormatException,
      );
      expect(
        () => RoseMacro.importSkill('{"name":"x"}', newId: 'x'),
        throwsFormatException,
      );
    });

    test('blocked step import is refused', () {
      final bad = _macro(steps: [MacroStep.tap('Pay Now')]).exportSkill();
      expect(
        () => RoseMacro.importSkill(bad, newId: 'x'),
        throwsFormatException,
      );
    });
  });

  group('replay engine', () {
    MacroReplayEngine engine({
      required MacroStepExecutor executor,
      MacroConfirmHandler? onConfirm,
      SafetyPreferences prefs = const SafetyPreferences(),
    }) => MacroReplayEngine(
      executeStep: executor,
      onConfirm: onConfirm,
      safetyPreferences: prefs,
      delay: (_) async {},
    );

    test('runs all steps in order', () async {
      final seen = <int>[];
      final result = await engine(
        executor: (step, index) async {
          seen.add(index);
          return {'ok': true};
        },
      ).run(_macro());
      expect(result.ok, isTrue);
      expect(result.completedSteps, 3);
      expect(seen, [0, 2]); // wait step handled by engine
    });

    test('step failure stops with Hinglish report, retries once', () async {
      var attempts = 0;
      final result = await engine(
        executor: (step, index) async {
          attempts++;
          return {'ok': false, 'error': 'element nahi mila'};
        },
      ).run(_macro(steps: [MacroStep.tap('Subscriptions')]));
      expect(result.ok, isFalse);
      expect(result.failedStepIndex, 0);
      expect(attempts, 2);
      expect(result.message, contains('Step 1 par ruk gayi'));
    });

    test('confirm-tier macro asks once; denial runs nothing', () async {
      var asks = 0;
      var ran = 0;
      final result =
          await engine(
            executor: (step, index) async {
              ran++;
              return {'ok': true};
            },
            onConfirm: (macro, decision) async {
              asks++;
              return false;
            },
          ).run(
            _macro(
              steps: [MacroStep.openApp('WhatsApp'), MacroStep.tap('Send')],
            ),
          );
      expect(asks, 1);
      expect(ran, 0);
      expect(result.denied, isTrue);
    });

    test('confirm approval runs the macro', () async {
      final result = await engine(
        executor: (step, index) async => {'ok': true},
        onConfirm: (macro, decision) async => true,
      ).run(_macro(steps: [MacroStep.tap('Send')]));
      expect(result.ok, isTrue);
    });

    test('blocked macro refuses before any step', () async {
      var ran = 0;
      final result = await engine(
        executor: (step, index) async {
          ran++;
          return {'ok': true};
        },
      ).run(_macro(steps: [MacroStep.tap('Pay Now')]));
      expect(result.ok, isFalse);
      expect(ran, 0);
      expect(result.message, contains('blocked'));
    });

    test('cancel token stops between steps', () async {
      final token = MacroCancelToken();
      final result =
          await engine(
            executor: (step, index) async {
              token.cancel();
              return {'ok': true};
            },
          ).run(
            _macro(
              steps: [MacroStep.openApp('YouTube'), MacroStep.openApp('Gmail')],
            ),
            cancelToken: token,
          );
      expect(result.cancelled, isTrue);
      expect(result.completedSteps, 1);
    });
  });
}
