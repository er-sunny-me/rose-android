import 'dart:convert';

import 'package:flutter/foundation.dart';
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
///
/// User apni pasand se skills edit/create/delete kar sakta hai
/// (Settings → Skills). User version SharedPreferences me rehta hai:
/// bundled skill edit karne se usi id par user override banta hai
/// (bundled original hamesha safe, Reset se wapas), aur bilkul nayi
/// skill apni slug id ke saath banti hai. Effective list me user
/// version hi jeet-ta hai — prompt injection aur manage_skills dono
/// wahi dekhte hain.
class Skill {
  /// Stable identity (slug). Active/usage isi se keyed hain, isliye
  /// naam badalne par bhi skill wahi rehti hai.
  final String id;
  final String name;
  final String description;
  final String version;
  final List<String> allowedTools;
  final String body;

  /// App ke saath aayi skill hai (override ho tab bhi true).
  final bool isBundled;

  /// Bundled skill ka user-edited version chal raha hai.
  final bool isEdited;

  const Skill({
    String? id,
    required this.name,
    required this.description,
    this.version = '',
    this.allowedTools = const [],
    required this.body,
    this.isBundled = false,
    this.isEdited = false,
  }) : id = id ?? name;

  bool get isUserCreated => !isBundled;

  Skill copyWith({
    String? name,
    String? description,
    String? body,
    bool? isBundled,
    bool? isEdited,
  }) => Skill(
    id: id,
    name: name ?? this.name,
    description: description ?? this.description,
    version: version,
    allowedTools: allowedTools,
    body: body ?? this.body,
    isBundled: isBundled ?? this.isBundled,
    isEdited: isEdited ?? this.isEdited,
  );

  /// User store (SharedPreferences) ke liye. Bundled original kabhi
  /// yahan save nahi hota — sirf user version/override.
  Map<String, dynamic> toStoredJson() => {
    'id': id,
    'name': name,
    'description': description,
    'version': version,
    'allowedTools': allowedTools,
    'body': body,
  };

  static Skill? fromStoredJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id']?.toString().trim() ?? '';
    final name = raw['name']?.toString().trim() ?? '';
    if (id.isEmpty || name.isEmpty) return null;
    final tools = raw['allowedTools'];
    return Skill(
      id: id,
      name: name,
      description: raw['description']?.toString() ?? '',
      version: raw['version']?.toString() ?? '',
      allowedTools: tools is List
          ? tools.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
          : const [],
      body: raw['body']?.toString() ?? '',
    );
  }

  Map<String, dynamic> toJson({
    required bool active,
    required int activations,
  }) => {
    'id': id,
    'name': name,
    'description': description,
    'version': version,
    'allowedTools': allowedTools,
    'active': active,
    'activations': activations,
    'source': isEdited
        ? 'user-edited (bundled original reset se wapas milega)'
        : isBundled
        ? 'bundled'
        : 'user-created',
  };
}

/// Naam se slug id: "Meri Research Skill!" -> "meri-research-skill".
/// Pure function, unit tested.
String slugifySkillName(String name) {
  final slug = name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return slug.isEmpty ? 'skill' : slug;
}

/// Effective skill list: bundled order pehle (override usi jagah
/// replace), phir user-created skills naam ke hisaab se. Pure
/// function, unit tested — yahi precedence prompt/manage_skills me
/// dikhti hai.
List<Skill> mergeSkills(List<Skill> bundled, List<Skill> userSkills) {
  final userById = {for (final s in userSkills) s.id: s};
  final merged = <Skill>[];
  for (final b in bundled) {
    final override = userById.remove(b.id);
    merged.add(
      override == null ? b : override.copyWith(isBundled: true, isEdited: true),
    );
  }
  final created = userById.values.toList()
    ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  merged.addAll(created);
  return merged;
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
    id: slugifySkillName(name),
    name: name,
    description: description,
    version: version,
    allowedTools: allowedTools,
    body: body,
    isBundled: true,
  );
}

/// Prompt block injected into both brains: skill catalog always,
/// active skill bodies in full. [active] holds skill ids. Pure
/// function, unit tested.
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
      '- ${s.name}${active.contains(s.id) ? ' [ACTIVE]' : ''}: ${s.description}',
    );
  }
  for (final s in skills.where((s) => active.contains(s.id))) {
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
  static const _userKey = 'rose_skills_user';

  List<Skill> _bundled = const [];
  List<Skill> _userSkills = const [];
  List<Skill> _skills = const [];
  Set<String> _active = {};
  Map<String, int> _usage = {};
  bool _loaded = false;
  Future<void>? _loading;

  /// Effective list (user version jeet-ta hai).
  List<Skill> get skills => _skills;
  Set<String> get active => Set.unmodifiable(_active);
  bool get isLoaded => _loaded;

  bool isActive(Skill skill) => _active.contains(skill.id);

  Skill? byId(String id) => _skills.where((s) => s.id == id).firstOrNull;

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    var bundled = <Skill>[];
    try {
      final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
      final paths =
          manifest
              .listAssets()
              .where(
                (p) =>
                    p.startsWith('assets/skills/') && p.endsWith('/SKILL.md'),
              )
              .toList()
            ..sort();
      for (final path in paths) {
        final content = await rootBundle.loadString(path);
        final folder = path.split('/')[2];
        bundled.add(parseSkillMarkdown(content, fallbackName: folder));
      }
    } catch (_) {
      // No bundled skills readable: user skills phir bhi chalengi.
      bundled = [];
    }
    _bundled = bundled;
    try {
      final prefs = await SharedPreferences.getInstance();
      _userSkills = _decodeUserSkills(prefs.getString(_userKey));
      _rebuild();
      _active = (prefs.getStringList(_activeKey) ?? const [])
          .where((id) => _skills.any((s) => s.id == id))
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
      _rebuild();
    }
    _loaded = true;
  }

  static List<Skill> _decodeUserSkills(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded.map(Skill.fromStoredJson).whereType<Skill>().toList();
    } catch (_) {
      return const [];
    }
  }

  void _rebuild() => _skills = mergeSkills(_bundled, _userSkills);

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_activeKey, _active.toList());
    await prefs.setString(_usageKey, jsonEncode(_usage));
    await prefs.setString(
      _userKey,
      jsonEncode(_userSkills.map((s) => s.toStoredJson()).toList()),
    );
  }

  String promptSection() => buildSkillsPromptSection(_skills, _active);

  Map<String, dynamic> listJson() => {
    'ok': true,
    'skills': _skills
        .map(
          (s) => s.toJson(
            active: _active.contains(s.id),
            activations: _usage[s.id] ?? 0,
          ),
        )
        .toList(),
    'note':
        'Skill activate karne se uske rules tumhari instructions '
        'me jud jate hain. Coding ke liye coding skill activate karo.',
  };

  Skill? _find(String nameOrId) {
    final q = nameOrId.trim().toLowerCase();
    return _skills
        .where((s) => s.id == q || s.name.toLowerCase() == q)
        .firstOrNull;
  }

  Future<Map<String, dynamic>> activate(String name) async {
    await ensureLoaded();
    final skill = _find(name);
    if (skill == null) {
      return {
        'ok': false,
        'error':
            'Skill "$name" nahi mili. Available: '
            '${_skills.map((s) => s.name).join(', ')}.',
      };
    }
    _active.add(skill.id);
    _usage[skill.id] = (_usage[skill.id] ?? 0) + 1;
    await _persist();
    return {
      'ok': true,
      'activated': skill.name,
      'activations': _usage[skill.id],
      // The body comes back in the tool result too, so a voice
      // session that started before activation still gets the rules.
      'guidance': skill.body,
      'note':
          'Skill active hai. Upar wali guidance abhi se follow karo; '
          'agle session se ye instructions me khud jud jayegi.',
    };
  }

  Future<Map<String, dynamic>> deactivate(String name) async {
    await ensureLoaded();
    final skill = _find(name);
    final removed = skill != null && _active.remove(skill.id);
    await _persist();
    return {
      'ok': true,
      'deactivated': skill?.name ?? name.trim(),
      'wasActive': removed,
    };
  }

  /// User skill save karo. [id] null = nayi skill (naam se slug id,
  /// takraav par -2, -3...). [id] diya ho to usi skill ka user
  /// version banta hai — bundled ho to override, original safe.
  /// Galti par Hinglish error message throw hota hai (UI dikhata hai).
  Future<Skill> saveUserSkill({
    String? id,
    required String name,
    required String description,
    required String body,
  }) async {
    await ensureLoaded();
    final cleanName = name.trim();
    final cleanBody = body.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('Skill ka naam khaali nahi ho sakta.');
    }
    if (cleanBody.isEmpty) {
      throw ArgumentError(
        'Instructions khaali nahi ho sakti — '
        'Rose ko kya karna hai, wo likho.',
      );
    }
    final clash = _skills.any(
      (s) => s.name.toLowerCase() == cleanName.toLowerCase() && s.id != id,
    );
    if (clash) {
      throw ArgumentError(
        '"$cleanName" naam ki skill pehle se hai — '
        'doosra naam rakho.',
      );
    }

    final String skillId;
    final Skill? existing = id == null ? null : byId(id);
    if (id == null) {
      var slug = slugifySkillName(cleanName);
      var n = 2;
      while (_skills.any((s) => s.id == slug)) {
        slug = '${slugifySkillName(cleanName)}-${n++}';
      }
      skillId = slug;
    } else {
      if (existing == null) {
        throw ArgumentError(
          'Skill nahi mili — list refresh karke '
          'dobara try karo.',
        );
      }
      skillId = id;
    }

    final saved = Skill(
      id: skillId,
      name: cleanName,
      description: description.trim(),
      version: existing?.version ?? '1.0.0',
      allowedTools: existing?.allowedTools ?? const [],
      body: cleanBody,
    );
    _userSkills = [
      for (final s in _userSkills)
        if (s.id != skillId) s,
      saved,
    ];
    _rebuild();
    await _persist();
    return byId(skillId)!;
  }

  /// User-created skill delete; bundled override delete = Reset
  /// (original wapas). Bundled original kabhi delete nahi hota.
  Future<void> deleteUserSkill(String id) async {
    await ensureLoaded();
    final wasUserCreated = byId(id)?.isUserCreated ?? false;
    _userSkills = _userSkills.where((s) => s.id != id).toList();
    if (wasUserCreated) {
      _active.remove(id);
      _usage.remove(id);
    }
    _rebuild();
    await _persist();
  }

  /// Bundled skill ko original par wapas lao (override hatao).
  Future<void> resetSkill(String id) => deleteUserSkill(id);

  @visibleForTesting
  Future<void> loadForTesting(List<Skill> bundled) async {
    _bundled = bundled;
    final prefs = await SharedPreferences.getInstance();
    _userSkills = _decodeUserSkills(prefs.getString(_userKey));
    _rebuild();
    _active = (prefs.getStringList(_activeKey) ?? const [])
        .where((id) => _skills.any((s) => s.id == id))
        .toSet();
    _usage = {};
    _loaded = true;
    _loading = null;
  }

  @visibleForTesting
  void resetForTesting() {
    _bundled = const [];
    _userSkills = const [];
    _skills = const [];
    _active = {};
    _usage = {};
    _loaded = false;
    _loading = null;
  }
}
