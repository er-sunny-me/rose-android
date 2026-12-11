import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Skills system (mobile, PC jaisa lekin halka).
///
/// Skills are bundled as `assets/skills/<name>/SKILL.md` with YAML-ish
/// frontmatter (name, description, version, allowed-tools) — same
/// format as Rose-PC. Activating a skill injects its body into both
/// brains' system prompts (Gemini Live at session start, Mercury on
/// every request). Tool declarations stay fixed; only guidance joins,
/// which is what a live voice session allows.
class Skill {
  final String name;
  final String description;
  final String version;
  final List<String> allowedTools;
  final String body;

  const Skill({
    required this.name,
    required this.description,
    this.version = '',
    this.allowedTools = const [],
    required this.body,
  });

  Map<String, dynamic> toJson({
    required bool active,
    required int activations,
  }) =>
      {
        'name': name,
        'description': description,
        'version': version,
        'allowedTools': allowedTools,
        'active': active,
        'activations': activations,
      };
}

/// Parse one SKILL.md. Pure function, unit tested.
Skill parseSkillMarkdown(String content, {String fallbackName = ''}) {
  var name = fallbackName;
  var description = '';
  var version = '';
  var allowedTools = <String>[];
  var body = content.trim();

  final lines = content.split('\n');
  if (lines.isNotEmpty && lines.first.trim() == '---') {
    final end = lines.indexWhere((l) => l.trim() == '---', 1);
    if (end > 0) {
      for (final line in lines.sublist(1, end)) {
        final idx = line.indexOf(':');
        if (idx <= 0) continue;
        final key = line.substring(0, idx).trim();
        var value = line.substring(idx + 1).trim();
        if (value.length >= 2 &&
            ((value.startsWith('"') && value.endsWith('"')) ||
                (value.startsWith("'") && value.endsWith("'")))) {
          value = value.substring(1, value.length - 1);
        }
        switch (key) {
          case 'name':
            name = value;
          case 'description':
            description = value;
          case 'version':
            version = value;
          case 'allowed-tools':
            allowedTools = value
                .replaceAll(RegExp(r'[\[\]]'), '')
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();
        }
      }
      body = lines.sublist(end + 1).join('\n').trim();
    }
  }
  return Skill(
    name: name,
    description: description,
    version: version,
    allowedTools: allowedTools,
    body: body,
  );
}

/// Prompt block injected into both brains: skill catalog always,
/// active skill bodies in full. Pure function, unit tested.
String buildSkillsPromptSection(List<Skill> skills, Set<String> active) {
  if (skills.isEmpty) return '';
  final buf = StringBuffer()
    ..writeln()
    ..writeln('Skills (manage_skills tool):')
    ..writeln(
      'Rose ke paas skills hain — kaam ke hisaab se sahi skill activate '
      'karke usi ke rules follow karo. Coding ka kaam ho to pehle '
      'manage_skills(action="activate", name="coding") chalao.',
    );
  for (final s in skills) {
    buf.writeln(
      '- ${s.name}${active.contains(s.name) ? ' [ACTIVE]' : ''}: ${s.description}',
    );
  }
  for (final s in skills.where((s) => active.contains(s.name))) {
    buf
      ..writeln()
      ..writeln('=== ACTIVE SKILL: ${s.name} (follow exactly) ===')
      ..writeln(s.body)
      ..writeln('=== END SKILL: ${s.name} ===');
  }
  return buf.toString();
}

class SkillsRegistry {
  SkillsRegistry._();
  static final SkillsRegistry instance = SkillsRegistry._();

  static const _activeKey = 'rose_skills_active';
  static const _usageKey = 'rose_skills_usage';

  List<Skill> _skills = const [];
  Set<String> _active = {};
  Map<String, int> _usage = {};
  bool _loaded = false;
  Future<void>? _loading;

  List<Skill> get skills => _skills;
  Set<String> get active => Set.unmodifiable(_active);
  bool get isLoaded => _loaded;

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final paths = manifest
          .listAssets()
          .where((p) =>
              p.startsWith('assets/skills/') && p.endsWith('/SKILL.md'))
          .toList()
        ..sort();
      final loaded = <Skill>[];
      for (final path in paths) {
        final content = await rootBundle.loadString(path);
        final folder = path.split('/')[2];
        loaded.add(parseSkillMarkdown(content, fallbackName: folder));
      }
      _skills = loaded;
      final prefs = await SharedPreferences.getInstance();
      _active = (prefs.getStringList(_activeKey) ?? const [])
          .where((n) => _skills.any((s) => s.name == n))
          .toSet();
      final rawUsage = prefs.getString(_usageKey);
      if (rawUsage != null) {
        final decoded = jsonDecode(rawUsage);
        if (decoded is Map) {
          _usage = decoded.map(
            (k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0),
          );
        }
      }
    } catch (_) {
      // No bundled skills readable: registry stays empty, prompts
      // simply carry no skills section. Never crash a session for it.
      _skills = const [];
    }
    _loaded = true;
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_activeKey, _active.toList());
    await prefs.setString(_usageKey, jsonEncode(_usage));
  }

  String promptSection() => buildSkillsPromptSection(_skills, _active);

  Map<String, dynamic> listJson() => {
        'ok': true,
        'skills': _skills
            .map((s) => s.toJson(
                  active: _active.contains(s.name),
                  activations: _usage[s.name] ?? 0,
                ))
            .toList(),
        'note': 'Skill activate karne se uske rules tumhari instructions '
            'me jud jate hain. Coding ke liye coding skill activate karo.',
      };

  Future<Map<String, dynamic>> activate(String name) async {
    await ensureLoaded();
    final skill = _skills.where((s) => s.name == name.trim()).firstOrNull;
    if (skill == null) {
      return {
        'ok': false,
        'error': 'Skill "$name" nahi mili. Available: '
            '${_skills.map((s) => s.name).join(', ')}.',
      };
    }
    _active.add(skill.name);
    _usage[skill.name] = (_usage[skill.name] ?? 0) + 1;
    await _persist();
    return {
      'ok': true,
      'activated': skill.name,
      'activations': _usage[skill.name],
      // The body comes back in the tool result too, so a voice
      // session that started before activation still gets the rules.
      'guidance': skill.body,
      'note': 'Skill active hai. Upar wali guidance abhi se follow karo; '
          'agle session se ye instructions me khud jud jayegi.',
    };
  }

  Future<Map<String, dynamic>> deactivate(String name) async {
    await ensureLoaded();
    final removed = _active.remove(name.trim());
    await _persist();
    return {'ok': true, 'deactivated': name.trim(), 'wasActive': removed};
  }
}
