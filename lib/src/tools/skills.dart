import 'dart:developer' as developer;

import 'tool.dart';

/// A skill: instructions (and optional files) the model loads only when a
/// task calls for them.
///
/// The model sees each skill's [name] and [description] in an index; when
/// it loads the skill it gets the [instructions] and the list of [files],
/// which it reads one at a time. This keeps detailed guidance out of the
/// prompt until it is needed.
///
/// Skills are host content: they reach the model as tool results, so write
/// them as you would a system prompt, and only load skills you trust. Keep
/// skill folders out of reach of the agent's own write tools, or it could
/// plant instructions for later runs.
final class Skill {
  /// Lowercase letters, digits and hyphens, at most 64 characters.
  final String name;

  /// When to use the skill, in a sentence or two (at most 1024 characters).
  final String description;

  /// The full instructions, sent when the skill is loaded.
  final String instructions;

  /// Paths of the skill's extra files (references, templates, examples).
  final List<String> files;

  /// Extra trigger phrases or example requests, appended to [description]
  /// in the index (front matter `when_to_use`, at most 1024 characters).
  final String? whenToUse;

  /// What to type after the skill's name when a user runs it, for example
  /// `[topic]` (front matter `argument-hint`). Shown by hosts only.
  final String? argumentHint;

  /// Names for positional arguments, so the instructions can say `$topic`
  /// instead of `$0` (front matter `arguments`, space-separated).
  final List<String> argumentNames;

  /// Whether the model may load the skill on its own. False keeps it out
  /// of the index and makes `load_skill` refuse it: only a user runs it
  /// (front matter `disable-model-invocation: true`), for workflows with
  /// side effects or ones the user wants to time.
  final bool modelInvocable;

  /// Whether a user may run the skill by name (front matter
  /// `user-invocable: false` hides it from hosts' skill menus).
  final bool userInvocable;

  /// A model the host may use when the user runs the skill (front matter
  /// `model`). Advisory: the harness doesn't switch models itself.
  final String? model;

  /// Every front matter value, including keys the harness doesn't use.
  final Map<String, String> metadata;

  final Future<String> Function(String path)? _read;

  Skill({
    required this.name,
    required this.description,
    required this.instructions,
    this.files = const [],
    this.whenToUse,
    this.argumentHint,
    this.argumentNames = const [],
    this.modelInvocable = true,
    this.userInvocable = true,
    this.model,
    this.metadata = const {},
    Future<String> Function(String path)? readFile,
  }) : _read = readFile {
    if (!validName.hasMatch(name)) {
      throw ArgumentError.value(name, 'name', 'Use a-z, 0-9 and -, up to 64');
    }
    if (description.trim().isEmpty || description.length > 1024) {
      throw ArgumentError.value(
        description,
        'description',
        'Describe when to use the skill in at most 1024 characters',
      );
    }
    if ((whenToUse?.length ?? 0) > 1024) {
      throw ArgumentError.value(
        whenToUse,
        'whenToUse',
        'Keep when_to_use to at most 1024 characters',
      );
    }
    for (final arg in argumentNames) {
      if (!_argName.hasMatch(arg)) {
        throw ArgumentError.value(
          arg,
          'argumentNames',
          'Use letters, digits and _, starting with a letter',
        );
      }
    }
  }

  static final _argName = RegExp(r'^[A-Za-z][A-Za-z0-9_]{0,31}$');

  /// A skill whose files are held in memory.
  factory Skill.withFiles({
    required String name,
    required String description,
    required String instructions,
    Map<String, String> files = const {},
    String? whenToUse,
    String? argumentHint,
    List<String> argumentNames = const [],
    bool modelInvocable = true,
    bool userInvocable = true,
    String? model,
  }) => Skill(
    name: name,
    description: description,
    instructions: instructions,
    files: files.keys.toList()..sort(),
    whenToUse: whenToUse,
    argumentHint: argumentHint,
    argumentNames: argumentNames,
    modelInvocable: modelInvocable,
    userInvocable: userInvocable,
    model: model,
    readFile: (path) async => files[path]!,
  );

  /// Parses a `SKILL.md`: YAML-style front matter with `name` and
  /// `description` between `---` lines, then the instructions.
  factory Skill.fromMarkdown(
    String markdown, {
    List<String> files = const [],
    Future<String> Function(String path)? readFile,
  }) {
    final (meta, body) = parseFrontMatter(markdown);
    final name = meta['name'];
    final description = meta['description'];
    if (name == null || description == null) {
      throw const FormatException(
        'SKILL.md needs front matter with a name and a description',
      );
    }
    String? opt(String key) {
      final v = meta[key]?.trim();
      return v == null || v.isEmpty ? null : v;
    }

    return Skill(
      name: name,
      description: description,
      instructions: body.trim(),
      files: files,
      whenToUse: opt('when_to_use') ?? opt('when-to-use'),
      argumentHint: opt('argument-hint'),
      argumentNames: _list(opt('arguments')),
      modelInvocable: !_isTrue(meta['disable-model-invocation']),
      userInvocable: !_isFalse(meta['user-invocable']),
      model: switch (opt('model')) {
        null || 'inherit' => null,
        final m => m,
      },
      metadata: Map.unmodifiable(meta),
      readFile: readFile,
    );
  }

  static bool _isTrue(String? v) => v?.trim().toLowerCase() == 'true';
  static bool _isFalse(String? v) => v?.trim().toLowerCase() == 'false';

  /// A space- or comma-separated list, or a `[a, b]` flow list.
  static List<String> _list(String? value) {
    if (value == null) return const [];
    var v = value.trim();
    if (v.startsWith('[') && v.endsWith(']')) v = v.substring(1, v.length - 1);
    return [
      for (final part in v.split(RegExp(r'[\s,]+')))
        if (part.replaceAll(RegExp('^["\']|["\']\$'), '').isNotEmpty)
          part.replaceAll(RegExp('^["\']|["\']\$'), ''),
    ];
  }

  /// The line the index shows: [description], then [whenToUse], on one
  /// line and at most [maxChars] long.
  String indexText({int maxChars = 1536}) {
    final text = _oneLine(
      whenToUse == null ? description : '$description $whenToUse',
    );
    return text.length <= maxChars
        ? text
        : '${text.substring(0, maxChars - 1)}…';
  }

  /// The instructions with [arguments] (what the user typed after the
  /// skill's name) filled in.
  ///
  /// `$ARGUMENTS` is the whole text, `$ARGUMENTS[n]` and `$n` (a single
  /// digit, counted from 0) the nth argument, and `$name` the argument at
  /// that name's position in [argumentNames]. Arguments are split on
  /// spaces; quotes keep words together. When the instructions use none of
  /// these and [arguments] isn't empty, they are appended as
  /// `ARGUMENTS: …`.
  String render([String arguments = '']) {
    final args = splitArguments(arguments);
    String at(int i) => i < args.length ? args[i] : '';
    var used = false;
    final names = {
      for (var i = 0; i < argumentNames.length; i++) argumentNames[i]: i,
    };
    final pattern = RegExp(
      r'\$ARGUMENTS\[(\d+)\]|\$ARGUMENTS(?![A-Za-z0-9_\[])|\$(\d)(?![A-Za-z0-9_])'
      r'|\$([A-Za-z][A-Za-z0-9_]*)(?![A-Za-z0-9_])',
    );
    final out = instructions.replaceAllMapped(pattern, (m) {
      if (m.group(1) case final n?) {
        used = true;
        return at(int.parse(n));
      }
      if (m.group(2) case final n?) {
        used = true;
        return at(int.parse(n));
      }
      if (m.group(3) case final name?) {
        final i = names[name];
        if (i == null) return m.group(0)!;
        used = true;
        return at(i);
      }
      used = true;
      return arguments.trim();
    });
    if (used || arguments.trim().isEmpty) return out;
    return '$out\n\nARGUMENTS: ${arguments.trim()}';
  }

  /// Splits [text] on whitespace, keeping `"quoted words"` and
  /// `'quoted words'` together (without the quotes).
  static List<String> splitArguments(String text) => [
    for (final m in RegExp(
      r'"([^"]*)"|'
      "'([^']*)'"
      r'|(\S+)',
    ).allMatches(text))
      m.group(1) ?? m.group(2) ?? m.group(3)!,
  ];

  static final validName = RegExp(r'^[a-z0-9][a-z0-9-]{0,63}$');

  /// The text of [path], one of [files].
  Future<String> readFile(String path) {
    final read = _read;
    if (read == null || !files.contains(path)) {
      throw ArgumentError.value(path, 'path', 'Not a file of this skill');
    }
    return read(path);
  }

  /// Splits `---`-delimited front matter (simple `key: value` lines,
  /// optionally quoted) from the rest of [markdown].
  ///
  /// Block values (`key: >` or `key: |` followed by indented lines) are
  /// folded or kept line by line. Throws [FormatException] when the front
  /// matter is never closed.
  static (Map<String, String>, String) parseFrontMatter(String markdown) {
    var text = markdown.replaceAll('\r\n', '\n');
    if (text.startsWith('\uFEFF')) text = text.substring(1);
    if (!text.startsWith('---\n')) return (const {}, text);
    final close = RegExp(r'^---[ \t]*$', multiLine: true);
    final match = close.allMatches(text, 4).firstOrNull;
    if (match == null) {
      throw const FormatException('The front matter has no closing ---');
    }
    final lines = text.substring(4, match.start).split('\n');
    final meta = <String, String>{};
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      final colon = line.indexOf(':');
      if (colon <= 0 || line.startsWith(' ') || line.startsWith('\t')) {
        continue;
      }
      var value = line.substring(colon + 1).trim();
      if (RegExp(r'^[>|][+-]?$').hasMatch(value)) {
        // A block value: the indented lines below.
        final block = <String>[];
        while (i + 1 < lines.length &&
            (lines[i + 1].startsWith(' ') ||
                lines[i + 1].startsWith('\t') ||
                lines[i + 1].trim().isEmpty)) {
          block.add(lines[++i].trim());
        }
        value =
            (value.startsWith('>') ? block.join(' ') : block.join('\n')).trim();
      } else if (value.length >= 2 &&
          value.startsWith('"') &&
          value.endsWith('"')) {
        // YAML double quotes: backslash escapes.
        value = value
            .substring(1, value.length - 1)
            .replaceAllMapped(
              RegExp(r'\\(.)'),
              (m) => switch (m[1]) {
                'n' => '\n',
                't' => '\t',
                final c => c!,
              },
            );
      } else if (value.length >= 2 &&
          value.startsWith("'") &&
          value.endsWith("'")) {
        // YAML single quotes: '' is a quote.
        value = value.substring(1, value.length - 1).replaceAll("''", "'");
      }
      meta[line.substring(0, colon).trim()] = value;
    }
    final rest = text.indexOf('\n', match.end);
    return (meta, rest < 0 ? '' : text.substring(rest + 1));
  }
}

/// Where skills come from (for example a folder of `SKILL.md` files; see
/// `DirectorySkillSource` in `io_tools.dart`).
abstract interface class SkillSource {
  Future<List<Skill>> loadSkills();
}

/// Gives an agent a library of skills: a `load_skill` tool whose
/// description is the index, and a `read_skill_file` tool. Add it to
/// `AgentSpec.toolProviders` (or its [tools] to `AgentSpec.tools`).
///
/// Index, instructions and files are capped so a large library can't
/// flood the context.
class SkillSet implements ToolProvider {
  final List<Skill> _skills;
  final List<SkillSource> sources;

  /// Longest index put in the `load_skill` description.
  final int maxIndexChars;

  /// Longest instructions or file text returned in one call.
  final int maxContentChars;

  /// Set when skills can contain the user's private data (for example a
  /// source backed by their notes): reading them then counts as a private
  /// read, so the standard permission mode asks before open-world calls.
  final bool containsPrivateData;

  SkillSet({
    List<Skill> skills = const [],
    this.sources = const [],
    this.maxIndexChars = 8000,
    this.maxContentChars = 50000,
    this.containsPrivateData = false,
  }) : _skills = List.of(skills);

  Future<Map<String, Skill>>? _loaded;

  /// Every skill, by name (sources are read once, again after a failure;
  /// the first skill with a name wins).
  Future<Map<String, Skill>> skills() => _loaded ??= _load();

  Future<Map<String, Skill>> _load() async {
    final byName = <String, Skill>{};
    void add(Skill s) {
      if (byName.containsKey(s.name)) {
        developer.log(
          'skill "${s.name}" defined twice; the first is used',
          name: 'agentic_harness.skills',
          level: 900,
        );
        return;
      }
      byName[s.name] = s;
    }

    _skills.forEach(add);
    var failed = false;
    for (final source in sources) {
      try {
        (await source.loadSkills()).forEach(add);
      } catch (e, st) {
        // Keep the other sources' skills; try this one again next time.
        failed = true;
        developer.log(
          'skill source failed: $e',
          name: 'agentic_harness.skills',
          error: e,
          stackTrace: st,
        );
      }
    }
    if (failed) _loaded = null;
    return byName;
  }

  /// Reads the sources again on the next run.
  void reload() => _loaded = null;

  /// Skills a user can run by name (for a host's `/` menu), sorted.
  Future<List<Skill>> userInvocable() async =>
      (await skills()).values.where((s) => s.userInvocable).toList()
        ..sort((a, b) => a.name.compareTo(b.name));

  /// The text to send as the user's message when they run skill [name]
  /// with [arguments] (for example `/summarize last week`): the rendered
  /// instructions, headed by the skill's name, with its file list.
  ///
  /// Works for user-only skills too. Throws [ArgumentError] when there is
  /// no such skill or it isn't [Skill.userInvocable].
  Future<String> invoke(String name, {String arguments = ''}) async {
    final skill = (await skills())[name];
    if (skill == null || !skill.userInvocable) {
      throw ArgumentError.value(name, 'name', 'No skill a user can run');
    }
    final args = arguments.trim();
    return _cap(
      _withFiles(
        skill,
        '# Skill: ${skill.name}${args.isEmpty ? '' : ' $args'}\n\n'
        '${skill.render(args)}',
      ),
    );
  }

  /// Instructions for skills [names], to put in a subagent's system prompt
  /// so it starts with them loaded. Unknown and user-only skills are
  /// skipped (see [unknown]); returns an empty string when none is left.
  Future<String> preload(Iterable<String> names) async {
    final all = await skills();
    final blocks = <String>[];
    for (final name in {...names}) {
      final skill = all[name];
      if (skill == null || !skill.modelInvocable) continue;
      blocks.add(
        _withFiles(skill, '# Skill: ${skill.name}\n\n${skill.instructions}'),
      );
    }
    if (blocks.isEmpty) return '';
    return _cap(
      'These skills are loaded for this task. Follow them.\n\n'
      '${blocks.join('\n\n---\n\n')}',
    );
  }

  /// Which of [names] [preload] would skip.
  Future<List<String>> unknown(Iterable<String> names) async {
    final all = await skills();
    return [
      for (final name in {...names})
        if (!(all[name]?.modelInvocable ?? false)) name,
    ];
  }

  /// Splits a `/name arguments` message. Null when [text] doesn't start
  /// with a slash and a valid skill name.
  static ({String name, String arguments})? parseInvocation(String text) {
    final m = RegExp(
      r'^/([a-z0-9][a-z0-9-]{0,63})(?:\s+([\s\S]*))?$',
    ).firstMatch(text.trim());
    if (m == null) return null;
    return (name: m.group(1)!, arguments: (m.group(2) ?? '').trim());
  }

  static String _withFiles(Skill skill, String text) {
    final files = skill.files.where((f) => !_control.hasMatch(f)).toList();
    if (files.isEmpty) return text;
    return '$text\n\nFiles in this skill (read them with read_skill_file '
        'when the instructions call for them):\n'
        '${files.map((f) => '- $f').join('\n')}';
  }

  /// `RunState` key holding the names of skills loaded in the run.
  static const loadedRunStateKey = 'agentic_harness.skills.loaded';

  @override
  Future<List<HarnessTool>> listTools() async {
    final skills = await this.skills();
    if (!skills.values.any((s) => s.modelInvocable)) return const [];
    return [
      _LoadSkillTool(this, _index(skills.values)),
      _ReadSkillFileTool(this),
    ];
  }

  String _index(Iterable<Skill> skills) {
    final lines = <String>[];
    var chars = 0;
    var left = 0;
    for (final s in skills) {
      if (!s.modelInvocable) continue;
      final line = '- ${s.name}: ${s.indexText()}';
      if (chars + line.length > maxIndexChars) {
        left++;
        continue;
      }
      chars += line.length + 1;
      lines.add(line);
    }
    if (left > 0) {
      lines.add(
        '- … and $left more: call load_skill with any name to list them all.',
      );
    }
    return lines.join('\n');
  }

  String _cap(String text) =>
      text.length <= maxContentChars
          ? text
          : '${text.substring(0, maxContentChars)}\n[… cut at $maxContentChars '
              'characters …]';
}

class _LoadSkillTool extends HarnessTool {
  final SkillSet set;
  final String index;
  _LoadSkillTool(this.set, this.index);

  @override
  String get name => 'load_skill';

  @override
  String get description =>
      'Load a skill: detailed instructions for a kind of task. Load the '
      'matching skill before starting such a task, and follow it. Available '
      'skills:\n$index';

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'properties': {
      'name': {'type': 'string', 'description': 'The skill to load.'},
      'reload': {
        'type': 'boolean',
        'description':
            'Load it again even if it was loaded earlier in this run (when '
            'its instructions are no longer in view).',
      },
    },
    'required': ['name'],
  };

  @override
  ToolAnnotations get annotations => ToolAnnotations.readOnlyLocal;

  @override
  bool get readsPrivateData => set.containsPrivateData;

  @override
  String displayLabel(Map<String, Object?> input) =>
      'Loading the ${input['name']} skill…';

  @override
  Future<ToolOutput> call(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final skills = await set.skills();
    final skill = skills['${input['name']}'];
    if (skill == null || !skill.modelInvocable) {
      final available = [
        for (final s in skills.values)
          if (s.modelInvocable) s.name,
      ]..sort();
      return ToolOutput.error(
        skill == null
            ? 'No skill named "${input['name']}". Available: '
                '${available.join(', ')}.'
            : 'The ${skill.name} skill can only be run by the user. '
                'Available: ${available.join(', ')}.',
      );
    }
    final loaded =
        context.runState.putIfAbsent(
              SkillSet.loadedRunStateKey,
              () => <String>{},
            )
            as Set<String>;
    if (input['reload'] != true && !loaded.add(skill.name)) {
      return ToolOutput.text(
        'The ${skill.name} skill is already loaded earlier in this run; '
        'follow it. If its instructions are no longer in view, call '
        'load_skill again with reload: true.',
        structured: {'skill': skill.name, 'alreadyLoaded': true},
      );
    }
    return ToolOutput.text(
      set._cap(
        SkillSet._withFiles(
          skill,
          '# Skill: ${skill.name}\n\n${skill.instructions}',
        ),
      ),
      structured: {
        'skill': skill.name,
        'files': skill.files.where((f) => !_control.hasMatch(f)).toList(),
      },
    );
  }
}

class _ReadSkillFileTool extends HarnessTool {
  final SkillSet set;
  _ReadSkillFileTool(this.set);

  @override
  String get name => 'read_skill_file';

  @override
  String get description =>
      'Read one of a loaded skill\'s files, by the path its instructions '
      'list.';

  @override
  Map<String, Object?> get inputSchema => const {
    'type': 'object',
    'properties': {
      'skill': {'type': 'string'},
      'path': {'type': 'string'},
    },
    'required': ['skill', 'path'],
  };

  @override
  ToolAnnotations get annotations => ToolAnnotations.readOnlyLocal;

  @override
  bool get readsPrivateData => set.containsPrivateData;

  @override
  String displayLabel(Map<String, Object?> input) =>
      'Reading ${input['path']} from the ${input['skill']} skill…';

  @override
  Future<ToolOutput> call(
    Map<String, Object?> input,
    ToolContext context,
  ) async {
    final skill = (await set.skills())['${input['skill']}'];
    if (skill == null) {
      return ToolOutput.error('No skill named "${input['skill']}".');
    }
    final path = '${input['path']}';
    if (!skill.files.contains(path)) {
      return ToolOutput.error(
        '${skill.name} has no file "$path". Its files: '
        '${skill.files.isEmpty ? '(none)' : skill.files.join(', ')}.',
      );
    }
    try {
      return ToolOutput.text(set._cap(await skill.readFile(path)));
    } catch (e) {
      return ToolOutput.error('Could not read $path (${e.runtimeType}).');
    }
  }
}

final _control = RegExp(r'[\x00-\x1f\x7f]');

String _oneLine(String text) =>
    text.replaceAll(RegExp(r'[\x00-\x1f\x7f]+'), ' ').trim();
