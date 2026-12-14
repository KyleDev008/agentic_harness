import 'dart:io';

import 'package:agentic_harness/agentic_harness.dart';
import 'package:agentic_harness/io_tools.dart';
import 'package:agentic_harness/testing.dart';
import 'package:test/test.dart';

ToolContext ctx() => ToolContext(
  cancel: CancelToken(),
  runId: 'r',
  toolUseId: 't',
  progress: (_) {},
  requestUserInput: (prompt, {inputType = 'text', choices, fields}) async => '',
  runState: {},
);

final invoices = Skill.withFiles(
  name: 'invoices',
  description: 'Use when writing or checking an invoice.',
  instructions: 'Always include the VAT number.\nSee template.md.',
  files: {'template.md': '# Invoice\nVAT: …'},
);

final refunds = Skill(
  name: 'refunds',
  description: 'Use for refund requests.',
  instructions: 'Refunds over R500 need a manager.',
);

void main() {
  group('Skill', () {
    test('parses SKILL.md front matter', () {
      final skill = Skill.fromMarkdown(
        '---\nname: pdf-forms\ndescription: "Fill in PDF forms."\n'
        'license: MIT\n---\n# PDF forms\n\nStep one.\n',
      );
      expect(skill.name, 'pdf-forms');
      expect(skill.description, 'Fill in PDF forms.');
      expect(skill.instructions, '# PDF forms\n\nStep one.');
      expect(
        () => Skill.fromMarkdown('# no front matter'),
        throwsFormatException,
      );
    });

    test('quoted values are unescaped like YAML', () {
      final skill = Skill.fromMarkdown(
        '---\nname: q\ndescription: "Say \\"hi\\" \\\\ bye"\n'
        "when_to_use: 'it''s time'\n---\nBody",
      );
      expect(skill.description, r'Say "hi" \ bye');
      expect(skill.whenToUse, "it's time");
    });

    test('names and descriptions are validated', () {
      expect(
        () => Skill(name: 'Bad Name', description: 'x', instructions: ''),
        throwsArgumentError,
      );
      expect(
        () => Skill(name: 'ok', description: ' ', instructions: ''),
        throwsArgumentError,
      );
    });
  });

  group('SkillSet', () {
    test(
      'the index lists skills; loading returns instructions and files',
      () async {
        final tools = await SkillSet(skills: [invoices, refunds]).listTools();
        final load = tools.firstWhere((t) => t.name == 'load_skill');
        final read = tools.firstWhere((t) => t.name == 'read_skill_file');
        expect(load.description, contains('- invoices: Use when writing'));
        expect(load.description, contains('- refunds: Use for refund'));

        final loaded = await load.call({'name': 'invoices'}, ctx());
        expect(loaded.text, startsWith('# Skill: invoices'));
        expect(loaded.text, contains('Always include the VAT number.'));
        expect(loaded.text, contains('- template.md'));

        final file = await read.call({
          'skill': 'invoices',
          'path': 'template.md',
        }, ctx());
        expect(file.text, '# Invoice\nVAT: …');

        final missing = await load.call({'name': 'payroll'}, ctx());
        expect(missing.isError, isTrue);
        expect(missing.text, contains('Available: invoices, refunds'));
        final noFile = await read.call({
          'skill': 'invoices',
          'path': '../secrets',
        }, ctx());
        expect(noFile.isError, isTrue);
        // Skills are host content, not the user's private data.
        expect(load.readsPrivateData, isFalse);
      },
    );

    test('the index and content are capped', () async {
      final many = [
        for (var i = 0; i < 50; i++)
          Skill(
            name: 'skill-$i',
            description: 'Description number $i, long enough to add up.',
            instructions: 'x' * 1000,
          ),
      ];
      final set = SkillSet(
        skills: many,
        maxIndexChars: 300,
        maxContentChars: 100,
      );
      final load = (await set.listTools()).first;
      expect(load.description, contains('call load_skill with any name'));
      final out = await load.call({'name': 'skill-49'}, ctx());
      expect(out.text, contains('[… cut at 100 characters …]'));
    });

    test('no skills means no tools', () async {
      expect(await SkillSet().listTools(), isEmpty);
    });

    test('an agent loads a skill and keeps open-world tools', () async {
      final fetch = FunctionTool(
        name: 'fetch',
        description: 'Fetches a page',
        inputSchema: const {'type': 'object'},
        annotations: ToolAnnotations.readOnlyRemote,
        run: (input, _) async => ToolOutput.text('page'),
      );
      final model = FakeModelClient([
        FakeTurn.tools([
          const FakeToolCall('s', 'load_skill', {'name': 'refunds'}),
        ]),
        FakeTurn.tools([const FakeToolCall('f', 'fetch', {})]),
        FakeTurn.text('Needs a manager.'),
      ]);
      final result =
          await const Runner()
              .run(
                AgentSpec(
                  name: 'support',
                  instructions: 'Help customers.',
                  model: model,
                  tools: [fetch],
                  toolProviders: [
                    SkillSet(skills: [invoices, refunds]),
                  ],
                ),
                input: AgentMessage.user('Refund R900 please'),
              )
              .result;
      expect(result.finalText, 'Needs a manager.');
      expect(
        model.lastToolResults(1).single.text,
        contains('Refunds over R500 need a manager.'),
      );
      // Loading a skill doesn't make the standard mode block open-world
      // calls afterwards.
      expect(model.lastToolResults(2).single.text, 'page');
    });
  });

  group('Skill front matter and arguments', () {
    test('parses the optional fields', () {
      final skill = Skill.fromMarkdown(
        '---\nname: standup\ndescription: Write a standup update.\n'
        'when_to_use: "Daily standup, status update"\n'
        'argument-hint: "[team] [day]"\narguments: team day\n'
        'disable-model-invocation: true\nmodel: claude-haiku-5-5\n'
        'license: MIT\n---\nTeam \$team on \$day.\n',
      );
      expect(skill.whenToUse, 'Daily standup, status update');
      expect(skill.argumentHint, '[team] [day]');
      expect(skill.argumentNames, ['team', 'day']);
      expect(skill.modelInvocable, isFalse);
      expect(skill.userInvocable, isTrue);
      expect(skill.model, 'claude-haiku-5-5');
      expect(skill.metadata['license'], 'MIT');
      expect(
        Skill.fromMarkdown(
          '---\nname: a\ndescription: A.\nuser-invocable: false\n'
          'model: inherit\narguments: [x, y]\n---\nBody',
        ),
        isA<Skill>()
            .having((s) => s.userInvocable, 'userInvocable', isFalse)
            .having((s) => s.model, 'model', isNull)
            .having((s) => s.argumentNames, 'argumentNames', ['x', 'y']),
      );
    });

    test('render fills in arguments', () {
      Skill body(String text, [List<String> names = const []]) => Skill(
        name: 's',
        description: 'S.',
        instructions: text,
        argumentNames: names,
      );
      expect(
        body(
          'All: \$ARGUMENTS. First: \$0, second: \$ARGUMENTS[1].',
        ).render('"big team" monday'),
        'All: "big team" monday. First: big team, second: monday.',
      );
      expect(
        body('Team \$team, \$HOME stays, \$9 empty.', ['team']).render('ops'),
        'Team ops, \$HOME stays,  empty.',
      );
      expect(
        body('No placeholders.').render('x y'),
        'No placeholders.\n\nARGUMENTS: x y',
      );
      expect(body('Costs \$50.').render(), 'Costs \$50.');
    });

    test('the index adds when_to_use and skips user-only skills', () async {
      final set = SkillSet(
        skills: [
          Skill(
            name: 'research',
            description: 'Research a topic.',
            whenToUse: 'When asked to look something up.',
            instructions: 'Cite sources.',
          ),
          Skill(
            name: 'deploy',
            description: 'Deploy the site.',
            instructions: 'Run the deploy.',
            modelInvocable: false,
          ),
        ],
      );
      final load = (await set.listTools()).first;
      expect(
        load.description,
        contains('- research: Research a topic. When asked to look'),
      );
      expect(load.description, isNot(contains('deploy')));
      final refused = await load.call({'name': 'deploy'}, ctx());
      expect(refused.isError, isTrue);
      expect(refused.text, contains('only be run by the user'));

      expect((await set.userInvocable()).map((s) => s.name), [
        'deploy',
        'research',
      ]);
      expect(
        await set.invoke('deploy', arguments: 'staging'),
        '# Skill: deploy staging\n\nRun the deploy.\n\nARGUMENTS: staging',
      );
      expect(() => set.invoke('missing'), throwsArgumentError);
    });

    test('only user-only skills means no tools', () async {
      final set = SkillSet(
        skills: [
          Skill(
            name: 'deploy',
            description: 'Deploy.',
            instructions: 'Go.',
            modelInvocable: false,
          ),
        ],
      );
      expect(await set.listTools(), isEmpty);
      expect(await set.userInvocable(), hasLength(1));
    });

    test('a second load in one run is short unless reload is set', () async {
      final load = (await SkillSet(skills: [refunds]).listTools()).first;
      final c = ctx();
      expect(
        (await load.call({'name': 'refunds'}, c)).text,
        contains('Refunds over R500'),
      );
      final again = await load.call({'name': 'refunds'}, c);
      expect(again.text, contains('already loaded'));
      expect(again.text, isNot(contains('Refunds over R500')));
      expect(
        (await load.call({'name': 'refunds', 'reload': true}, c)).text,
        contains('Refunds over R500'),
      );
      // Another run starts fresh.
      expect(
        (await load.call({'name': 'refunds'}, ctx())).text,
        contains('Refunds over R500'),
      );
    });

    test('parseInvocation splits /name arguments', () {
      expect(SkillSet.parseInvocation('/standup ops monday'), (
        name: 'standup',
        arguments: 'ops monday',
      ));
      expect(SkillSet.parseInvocation('  /standup  '), (
        name: 'standup',
        arguments: '',
      ));
      expect(SkillSet.parseInvocation('/Bad'), isNull);
      expect(SkillSet.parseInvocation('hello /standup'), isNull);
    });
  });

  group('SubagentTool skills', () {
    test('preloads skills into the subagent prompt', () async {
      final child = FakeModelClient([FakeTurn.text('done')]);
      final set = SkillSet(skills: [invoices, refunds]);
      final tool = SubagentTool(
        agent: AgentSpec(name: 'helper', instructions: 'Base.', model: child),
        name: 'delegate_task',
        description: 'Delegate.',
        skills: set,
      );
      final props = tool.inputSchema['properties'] as Map;
      expect(props.containsKey('skills'), isTrue);
      expect(
        tool.displayLabel({
          'task': 't',
          'skills': ['refunds'],
        }),
        'Delegating to helper (with refunds)…',
      );

      final out = await tool.call({
        'task': 'Handle the refund',
        'skills': ['refunds', 'invoices'],
      }, ctx());
      expect(out.text, 'done');
      final system = child.requests.single.system!;
      expect(system, startsWith('Base.\n\nThese skills are loaded'));
      expect(system, contains('Refunds over R500 need a manager.'));
      expect(system, contains('# Skill: invoices'));
      expect(system, contains('- template.md'));

      final bad = await tool.call({
        'task': 'x',
        'skills': ['payroll'],
      }, ctx());
      expect(bad.isError, isTrue);
      expect(bad.text, contains('payroll'));
    });

    test('without a skill set there is no skills input', () {
      final tool = SubagentTool(
        agent: AgentSpec(
          name: 'helper',
          instructions: 'Base.',
          model: FakeModelClient([]),
        ),
        name: 'd',
        description: 'D',
      );
      expect((tool.inputSchema['properties'] as Map).keys, ['task']);
    });
  });

  group('DirectorySkillSource', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('skills_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    void write(String rel, String text) {
      final f = File('${dir.path}/$rel');
      f.parent.createSync(recursive: true);
      f.writeAsStringSync(text);
    }

    test('reads skill folders and their files', () async {
      write(
        'invoices/SKILL.md',
        '---\nname: invoices\ndescription: Invoices.\n---\nUse the template.',
      );
      write('invoices/template.md', 'TEMPLATE');
      write('invoices/.hidden', 'secret');
      write('invoices/data.bin', String.fromCharCodes([0, 1, 2]));
      write('broken/SKILL.md', 'no front matter');
      write('notaskill/readme.md', 'hi');

      final skills = await DirectorySkillSource(dir.path).loadSkills();
      expect(skills.map((s) => s.name), ['invoices']);
      final skill = skills.single;
      expect(skill.instructions, 'Use the template.');
      expect(skill.files, ['data.bin', 'template.md']);
      expect(await skill.readFile('template.md'), 'TEMPLATE');
      await expectLater(
        skill.readFile('data.bin'),
        throwsA(isA<FileSystemException>()),
      );
      expect(() => skill.readFile('.hidden'), throwsArgumentError);
    });

    test('large files are refused', () async {
      write(
        'big/SKILL.md',
        '---\nname: big\ndescription: Big.\n---\nRead huge.txt.',
      );
      write('big/huge.txt', 'x' * 2000);
      final skill =
          (await DirectorySkillSource(
                dir.path,
                maxFileBytes: 1000,
              ).loadSkills())
              .single;
      await expectLater(
        skill.readFile('huge.txt'),
        throwsA(isA<FileSystemException>()),
      );
    });
  });

  group('review regressions', () {
    test('front matter: BOM, block values and a missing closer', () {
      final skill = Skill.fromMarkdown(
        '\uFEFF---\nname: notes\ndescription: >\n  Use for notes\n  and memos.\n'
        'extra: |\n  line one\n  line two\n---\nBody\n',
      );
      expect(skill.description, 'Use for notes and memos.');
      expect(skill.instructions, 'Body');
      final (meta, _) = Skill.parseFrontMatter(
        '---\nname: a\nextra: |\n  one\n  two\n---\n',
      );
      expect(meta['extra'], 'one\ntwo');
      expect(
        () => Skill.fromMarkdown('---\nname: a\ndescription: b\nno closer'),
        throwsFormatException,
      );
      // `----` is not a closer.
      expect(
        () => Skill.fromMarkdown('---\nname: a\ndescription: b\n----\nBody'),
        throwsFormatException,
      );
    });

    test(
      'a failing source is retried and does not hide other skills',
      () async {
        final source = _FlakySource();
        final set = SkillSet(skills: [refunds], sources: [source]);
        expect((await set.skills()).keys, ['refunds']);
        expect((await set.skills()).keys, containsAll(['refunds', 'flaky']));
        expect(source.calls, 2);
      },
    );

    test('skills can be marked as private data', () async {
      final tools =
          await SkillSet(
            skills: [refunds],
            containsPrivateData: true,
          ).listTools();
      expect(tools.every((t) => t.readsPrivateData), isTrue);
    });
  });
}

class _FlakySource implements SkillSource {
  int calls = 0;
  @override
  Future<List<Skill>> loadSkills() async {
    if (++calls == 1) throw const FileSystemException('busy');
    return [Skill(name: 'flaky', description: 'Flaky.', instructions: 'x')];
  }
}
