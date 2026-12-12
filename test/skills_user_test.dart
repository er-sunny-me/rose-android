import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:rose_agent/services/skills.dart';

const _bundledCoding = Skill(
  id: 'coding',
  name: 'coding',
  description: 'Bundled coding skill',
  version: '1.0.0',
  body: 'Bundled rules.',
  isBundled: true,
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('slugifySkillName', () {
    test('naam se saaf slug banta hai', () {
      expect(slugifySkillName('Meri Research Skill!'), 'meri-research-skill');
      expect(slugifySkillName('  study_help  '), 'study-help');
      expect(slugifySkillName('!!!'), 'skill');
    });
  });

  group('mergeSkills precedence', () {
    test('user override bundled ko replace karta hai, original order wahi', () {
      const override = Skill(
        id: 'coding',
        name: 'coding-pro',
        description: 'Mera version',
        body: 'Mere rules.',
      );
      const created = Skill(
        id: 'research',
        name: 'research',
        description: 'Research',
        body: 'Research rules.',
      );
      final merged = mergeSkills([_bundledCoding], [created, override]);
      expect(merged.map((s) => s.id), ['coding', 'research']);
      expect(merged.first.name, 'coding-pro');
      expect(merged.first.body, 'Mere rules.');
      expect(merged.first.isBundled, isTrue);
      expect(merged.first.isEdited, isTrue);
      expect(merged.last.isUserCreated, isTrue);
    });

    test('override na ho to bundled original hi rehta hai', () {
      final merged = mergeSkills([_bundledCoding], const []);
      expect(merged.single.body, 'Bundled rules.');
      expect(merged.single.isEdited, isFalse);
    });
  });

  group('SkillsRegistry user skills', () {
    late SkillsRegistry registry;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      registry = SkillsRegistry.instance;
      registry.resetForTesting();
      await registry.loadForTesting([_bundledCoding]);
    });

    tearDown(() => registry.resetForTesting());

    test(
      'bundled edit = override, prompt me user version, reset se original',
      () async {
        await registry.activate('coding');
        final saved = await registry.saveUserSkill(
          id: 'coding',
          name: 'coding',
          description: 'Mera coding tareeka',
          body: 'Mere apne rules.',
        );
        expect(saved.isEdited, isTrue);
        expect(registry.byId('coding')!.body, 'Mere apne rules.');
        // Active state id se keyed hai — edit ke baad bhi ON rehta hai.
        expect(registry.isActive(saved), isTrue);
        expect(registry.promptSection(), contains('Mere apne rules.'));
        expect(registry.promptSection(), isNot(contains('Bundled rules.')));
        // manage_skills list/activate bhi user version dekhte hain.
        final list = registry.listJson()['skills'] as List;
        expect((list.single as Map)['source'], contains('user-edited'));
        final act = await registry.activate('coding');
        expect(act['guidance'], 'Mere apne rules.');

        await registry.resetSkill('coding');
        expect(registry.byId('coding')!.body, 'Bundled rules.');
        expect(registry.byId('coding')!.isEdited, isFalse);
        expect(registry.isActive(registry.byId('coding')!), isTrue);
      },
    );

    test(
      'nayi skill banti hai, slug takraav par -2, delete se hat ti hai',
      () async {
        final a = await registry.saveUserSkill(
          name: 'Research',
          description: 'Gehri research',
          body: 'Pehle sources, phir jawab.',
        );
        expect(a.id, 'research');
        expect(a.isUserCreated, isTrue);
        final b = await registry.saveUserSkill(
          name: 'research!',
          description: 'Doosri',
          body: 'Alag rules.',
        );
        expect(b.id, 'research-2');

        await registry.activate('research');
        expect(registry.promptSection(), contains('Pehle sources'));
        await registry.deleteUserSkill('research');
        expect(registry.byId('research'), isNull);
        expect(registry.active, isNot(contains('research')));
        expect(registry.byId('research-2'), isNotNull);
      },
    );

    test('rename par id wahi, active bana rehta hai', () async {
      final created = await registry.saveUserSkill(
        name: 'study',
        description: 'Padhai',
        body: 'Quiz lo.',
      );
      await registry.activate(created.id);
      final renamed = await registry.saveUserSkill(
        id: created.id,
        name: 'padhai-help',
        description: 'Padhai',
        body: 'Quiz lo, phir samjhao.',
      );
      expect(renamed.id, 'study');
      expect(renamed.name, 'padhai-help');
      expect(registry.isActive(renamed), isTrue);
      // Naye naam se bhi activate hota hai (manage_skills).
      final act = await registry.activate('padhai-help');
      expect(act['ok'], isTrue);
    });

    test(
      'validation: khaali naam/instructions aur duplicate naam reject',
      () async {
        expect(
          () => registry.saveUserSkill(name: '  ', description: '', body: 'x'),
          throwsArgumentError,
        );
        expect(
          () => registry.saveUserSkill(name: 'x', description: '', body: ' '),
          throwsArgumentError,
        );
        expect(
          () => registry.saveUserSkill(
            name: 'CODING',
            description: '',
            body: 'x',
          ),
          throwsArgumentError,
        );
      },
    );

    test('user skills SharedPreferences me persist hoti hain', () async {
      await registry.saveUserSkill(
        id: 'coding',
        name: 'coding',
        description: 'Edited',
        body: 'Persisted rules.',
      );
      await registry.saveUserSkill(
        name: 'notes',
        description: 'Notes',
        body: 'Short notes banao.',
      );
      // Dobara load (app restart jaisa): wahi user version mile.
      registry.resetForTesting();
      await registry.loadForTesting([_bundledCoding]);
      expect(registry.byId('coding')!.body, 'Persisted rules.');
      expect(registry.byId('coding')!.isEdited, isTrue);
      expect(registry.byId('notes')!.body, 'Short notes banao.');
    });
  });
}
