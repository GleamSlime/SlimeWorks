import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.writing;

const _tools = [
  FormatTool(Icons.format_bold_rounded, 'Bold'),
  FormatTool(Icons.format_italic_rounded, 'Italic'),
  FormatTool(Icons.format_underlined_rounded, 'Underline'),
  FormatTool(Icons.format_quote_rounded, 'Quote'),
];

final List<MotionEntry> writingEntries = [
  MotionEntry(
    id: 'format-bar',
    name: 'Format bar',
    component: 'FormatBar',
    file: 'format_bar',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Switches that sit side by side melt into one shape when both are on. Aa turns the bar over to paragraph styles.',
    approach: 'Each switch has a value between off and on, and the corners it shares with a neighbour are squared by the smaller of the two. The letters Aa redraw themselves as a cross, using the legs of the capital.',
    apis: ['ValuesBuilder', 'SpringBuilder', 'CustomPainter', 'AnimatedSize'],
    performance: 'One painter behind all the switches.',
    accessibility: 'Switches report on and off by name, and every target is 48 px. The style button names the current style.',
    keywords: ['toolbar', 'editor', 'rich text', 'bold', 'italic', 'markdown'],
    hint: 'Switch some on, then tap Aa',
    knobs: const [
      ColorKnob('color', 'Active', Color(0xFF3F4FA3)),
      RangeKnob('icon', 'Icons', 22, min: 16, max: 28, unit: ' px'),
    ],
    state: 'Set<int> _on = {0}; int _style = 0; bool _styles = false;',
    demo: (context, k) => Hold<(Set<int>, int, bool)>((const {0}, 0, false), (
      context,
      v,
      set,
    ) {
      final (on, style, open) = v;
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: 110,
                child: Center(
                  child: AnimatedDefaultTextStyle(
                    duration: Motion.duration(
                      context,
                      const Duration(milliseconds: 240),
                    ),
                    style: Prose.style(context, const [20.0, 31.0, 25.0][style])
                        .copyWith(
                          height: 1.2,
                          fontWeight: on.contains(0)
                              ? FontWeight.w700
                              : FontWeight.w400,
                          fontStyle: on.contains(1)
                              ? FontStyle.italic
                              : FontStyle.normal,
                          decoration: on.contains(2)
                              ? TextDecoration.underline
                              : TextDecoration.none,
                        ),
                    child: Text(
                      on.contains(3)
                          ? '“Pears let go in the dark”'
                          : 'Pears let go in the dark',
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 18),
              FormatBar(
                tools: _tools,
                active: on,
                onToggle: (i) => set((
                  on.contains(i) ? ({...on}..remove(i)) : {...on, i},
                  style,
                  open,
                )),
                styles: const ['Body', 'Title', 'Heading'],
                style: style,
                onStyle: (i) => set((on, i, open)),
                stylesOpen: open,
                onStylesOpen: (o) => set((on, style, o)),
                activeColor: k.color('color'),
                iconSize: k.number('icon'),
              ),
            ],
          ),
        ),
      );
    }),
    code: (k) =>
        '''
FormatBar(
  tools: const [
    FormatTool(Icons.format_bold, 'Bold'),
    FormatTool(Icons.format_italic, 'Italic'),
  ],
  active: _on,
  onToggle: (i) => setState(
    () => _on.contains(i) ? _on.remove(i) : _on.add(i),
  ),
  styles: const ['Body', 'Title'],
  style: _style,
  onStyle: (i) => setState(() => _style = i),
  stylesOpen: _styles,
  onStylesOpen: (o) => setState(() => _styles = o),
  activeColor: ${k.colorCode('color')},
  iconSize: ${k.numCode('icon')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(Icons.format_italic_rounded);
      await s.wait(700);
      await s.tap(Icons.format_underlined_rounded);
      await s.wait(700);
      await s.tap(Icons.format_italic_rounded);
      await s.wait(700);
      await s.tap(FormatBar, at: const Alignment(-0.8, 0));
      await s.wait(700);
      await s.tap('Title');
      await s.wait(700);
      await s.tap(FormatBar, at: const Alignment(-0.8, 0));
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'save-indicator',
    name: 'Save indicator',
    component: 'SaveIndicator',
    file: 'save_indicator',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A quiet line that says where your words are. One ring opens, closes, breaks into dashes or asks for attention.',
    approach: 'All states are drawn by the same painter, which blends from the last state to the next. When saving ends the ring completes its turn before it closes, so there is no jump.',
    apis: [
      'AnimationController',
      'CustomPainter',
      'PathMetric',
      'AnimatedSwitcher',
    ],
    performance: 'Turns only while saving; otherwise nothing runs.',
    accessibility: 'The label is a live region, so changes are announced without moving focus. State is never shown by colour alone.',
    keywords: ['autosave', 'sync', 'offline', 'draft', 'status', 'cloud'],
    hint: 'Choose a state',
    knobs: const [
      RangeKnob('size', 'Ring', 22, min: 14, max: 32, unit: ' px'),
      ColorKnob('color', 'Saved', Color(0xFF23845B)),
    ],
    state: 'SaveState _save = SaveState.idle;',
    demo: (context, k) => Hold<SaveState>(
      SaveState.idle,
      (context, state, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Sheet(
                padding: const EdgeInsets.fromLTRB(18, 8, 8, 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  heightFactor: 1,
                  child: SaveIndicator(
                    state: state,
                    onRetry: () => set(SaveState.saving),
                    size: k.number('size'),
                    savedColor: k.color('color'),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final (label, value) in const [
                    ('Save', SaveState.saving),
                    ('Done', SaveState.saved),
                    ('Go offline', SaveState.offline),
                    ('Fail', SaveState.failed),
                  ])
                    TextButton(onPressed: () => set(value), child: Text(label)),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
SaveIndicator(
  state: _save,
  onRetry: () => setState(() => _save = SaveState.saving),
  size: ${k.numCode('size')},
  savedColor: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Save');
      await s.wait(1300);
      await s.tap('Fail');
      await s.wait(1000);
      await s.tap('Try again');
      await s.wait(1000);
      await s.tap('Go offline');
      await s.wait(1000);
      await s.tap('Save');
      await s.wait(1000);
      await s.tap('Done');
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'correctable-text',
    name: 'Correction in place',
    component: 'CorrectableText',
    file: 'correctable_text',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Accept a correction and only that word is swapped. The rest of the line makes room for it.',
    approach: 'Old and new text are compared word by word from both ends. Words they share move from their old place to the new one; the middle is exchanged, the old word sinking as the new one rises.',
    apis: ['TextPainter', 'AnimationController', 'CustomPainter'],
    performance: 'One layout per change. Fading uses a layer the size of a single word for a few frames.',
    accessibility: 'Read as one text. Each issue is offered as a named action, so it can be reviewed without hitting a small word.',
    keywords: ['spelling', 'grammar', 'proofreading', 'typo', 'edit', 'diff'],
    hint: 'Tap an underlined word',
    knobs: const [
      RangeKnob.ms('duration', 'Correction', 620, min: 250, max: 1600),
      ColorKnob('color', 'Corrected', Color(0xFF23845B)),
    ],
    state: "String _text = 'A seperate room';",
    demo: (context, k) => _Proof(k: k),
    code: (k) =>
        '''
CorrectableText(
  text: _text,
  issues: [
    if (_text.contains('seperate')) const TextIssue(2, 10),
  ],
  onIssueTap: (issue) => setState(
    () => _text = _text.replaceRange(issue.start, issue.end, 'separate'),
  ),
  duration: ${k.msCode('duration')},
  correctedColor: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Next');
      await s.wait(500);
      await s.tap('fix');
      await s.wait(1100);
      await s.tap('Next');
      await s.wait(500);
      await s.tap('fix');
      await s.wait(1100);
      await s.tap('Next');
      await s.wait(500);
      await s.tap('fix');
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'character-budget',
    name: 'Character budget',
    component: 'CharacterBudget',
    file: 'character_budget',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'A small ring that fills as you write. When room runs short it grows and counts; past the limit it shakes its head.',
    approach: 'Fill, size and shake are three springs with new targets for each character. Going over alternates the target from side to side, so fast typing shakes harder.',
    apis: ['SpringBuilder', 'TweenAnimationBuilder', 'CustomPainter'],
    performance: 'A single small painter.',
    accessibility: 'Says how many characters are left, and only announces it once room runs short.',
    keywords: ['limit', 'counter', 'composer', 'post', 'length', 'ring'],
    hint: 'Keep typing',
    knobs: const [
      RangeKnob('warn', 'Counts from', 12, min: 4, max: 30),
      RangeKnob('size', 'Size', 48, min: 36, max: 64, unit: ' px'),
    ],
    state: 'int _used = 0;',
    demo: (context, k) => Keep<TextEditingController>(
      create: (_) => TextEditingController(text: 'Pears let go'),
      dispose: (c) => c.dispose(),
      builder: (context, c) => Sheet(
        padding: const EdgeInsets.fromLTRB(18, 8, 12, 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('field'),
                controller: c,
                maxLines: 3,
                minLines: 3,
                style: Prose.style(context, 18),
                decoration: const InputDecoration(
                  border: InputBorder.none,
                  hintText: 'One line about your book',
                ),
              ),
            ),
            const SizedBox(width: 8),
            ValueListenableBuilder(
              valueListenable: c,
              builder: (context, value, _) => CharacterBudget(
                used: value.text.characters.length,
                limit: 36,
                warnAt: k.number('warn').round(),
                size: k.number('size'),
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    TextField(
      onChanged: (t) => setState(() => _used = t.characters.length),
    ),
    CharacterBudget(
      used: _used,
      limit: 140,
      warnAt: ${k.numCode('warn')},
      size: ${k.numCode('size')},
    ),
  ],
)''',
    script: (s) async {
      await s.wait(300);
      await s.type('field', ' one after another in the dark', perKey: 100);
      await s.wait(700);
      s.unfocus();
      await s.wait(500);
    },
  ),
  MotionEntry(
    id: 'focus-paragraphs',
    name: 'Focus mode',
    component: 'FocusParagraphs',
    file: 'focus_paragraphs',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Pick a paragraph and the others step back, further the further away they are. The page glides so your place stays put.',
    approach: 'Ink strength falls by a fixed share per paragraph of distance, and the scroll view brings the current one to a chosen height. Colour is animated, not opacity, so no layers are needed.',
    apis: [
      'TweenAnimationBuilder',
      'ScrollPosition.ensureVisible',
      'ScrollController',
    ],
    performance: 'Only paragraphs whose strength changes are repainted.',
    accessibility: 'Paragraphs are buttons that report which one is selected. Dimming never hides text from a screen reader.',
    keywords: ['distraction free', 'typewriter', 'dim', 'editor', 'zen'],
    hint: 'Tap a paragraph, tap it again to leave',
    knobs: const [
      RangeKnob('dim', 'Fading', 0.5, min: 0.25, max: 0.9, decimals: 2),
      RangeKnob.ms('duration', 'Glide', 460, min: 150, max: 1200),
    ],
    state: 'int? _paragraph;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, at, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 306,
          child: FocusParagraphs(
            height: 330,
            paragraphs: const [
              'The road ran along the salt pans, white on both sides.',
              'Tomas counted the marker stones out loud. At the ninth he stopped.',
              'Somebody had moved it a few steps toward the sea.',
              'He set down his bag and listened. The wind had dropped.',
              'A long way off a bell was ringing without any hurry.',
              'By evening he had found three more.',
            ],
            current: at,
            onFocus: set,
            style: Prose.style(context, 19),
            dim: k.number('dim'),
            duration: k.ms('duration'),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
FocusParagraphs(
  paragraphs: const [
    'The road ran along the salt pans.',
    'Tomas counted the marker stones.',
    'Somebody had moved the ninth.',
  ],
  current: _paragraph,
  onFocus: (i) => setState(() => _paragraph = i),
  dim: ${k.numCode('dim', 2)},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(
        'Tomas counted the marker stones out loud. At the ninth he stopped.',
      );
      await s.wait(1000);
      await s.tap('He set down his bag and listened. The wind had dropped.');
      await s.wait(1100);
      await s.tap('Somebody had moved it a few steps toward the sea.');
      await s.wait(1000);
      await s.tap('Somebody had moved it a few steps toward the sea.');
      await s.wait(800);
    },
  ),
];

/// A paragraph with three mistakes and somebody to point them out.
class _Proof extends StatefulWidget {
  const _Proof({required this.k});
  final KnobValues k;

  @override
  State<_Proof> createState() => _ProofState();
}

class _ProofState extends State<_Proof> {
  static const _draft =
      'She recieved the letter on tuesday and read it alot before the lamp went out.';
  static const _fixes = {
    'recieved': 'received',
    'tuesday': 'Tuesday',
    'alot': 'many times',
  };
  String _text = _draft;
  String? _at;

  List<TextIssue> get _issues => [
    for (final w in _fixes.keys)
      if (_text.contains(w))
        TextIssue(_text.indexOf(w), _text.indexOf(w) + w.length),
  ];

  void _look(TextIssue i) =>
      setState(() => _at = _text.substring(i.start, i.end));

  @override
  Widget build(BuildContext context) {
    final issues = _issues;
    final at = _at;
    final done = issues.isEmpty;
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 312,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 140,
              child: SingleChildScrollView(
                child: CorrectableText(
                  text: _text,
                  issues: issues,
                  selected: at == null
                      ? null
                      : TextIssue(
                          _text.indexOf(at),
                          _text.indexOf(at) + at.length,
                        ),
                  onIssueTap: _look,
                  style: Prose.style(context, 21),
                  duration: widget.k.ms('duration'),
                  correctedColor: widget.k.color('color'),
                ),
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 52,
              child: AnimatedSwitcher(
                duration: Motion.duration(
                  context,
                  const Duration(milliseconds: 200),
                ),
                child: at != null
                    ? FilledButton(
                        key: const ValueKey('fix'),
                        onPressed: () => setState(() {
                          final i = _text.indexOf(at);
                          _text = _text.replaceRange(
                            i,
                            i + at.length,
                            _fixes[at]!,
                          );
                          _at = null;
                        }),
                        child: Text(
                          'Change to “${_fixes[at]}”',
                          style: const TextStyle(fontFamily: Fonts.serif),
                        ),
                      )
                    : TextButton(
                        key: ValueKey(done),
                        onPressed: () => done
                            ? setState(() => _text = _draft)
                            : _look(issues.first),
                        child: Text(done ? 'Start over' : 'Next'),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
