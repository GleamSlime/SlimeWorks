import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.reading;

const _paper = Color(0xFFFBF6EA);
const _sepia = Color(0xFF33261C);

TextStyle _print(double size, {FontWeight weight = FontWeight.w400}) =>
    TextStyle(
      fontFamily: 'Literata',
      fontSize: size,
      height: 1.5,
      letterSpacing: 0,
      fontWeight: weight,
      color: _sepia,
    );

const _chapters = [
  ChapterSpan('The gate', 14),
  ChapterSpan('Lower rows', 22),
  ChapterSpan('What the pears knew', 9),
  ChapterSpan('A letter from the coast', 27),
  ChapterSpan('Frost', 12),
  ChapterSpan('The long ladder', 18),
  ChapterSpan('Ines leaves', 8),
];

final List<MotionEntry> readingEntries = [
  MotionEntry(
    id: 'page-curl',
    name: 'Page curl',
    component: 'PageCurl',
    file: 'page_curl',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Pull a page by its corner and it folds where paper would. Let go early and it falls back.',
    approach: 'The crease is the line halfway between the corner and where the corner came from. The page is clipped on one side of it and the other side is mirrored across. The corner is held within reach of the spine, because paper bends but does not stretch.',
    apis: [
      'CustomClipper',
      'CustomPainter',
      'AnimationController',
      'LinearGradient',
    ],
    performance: 'Only two pages are built. Text is never redrawn during a turn; the clip and one shaded shape are.',
    accessibility: 'Announces the page number and can be turned with the increase and decrease actions. With reduced motion pages change at once.',
    keywords: ['book', 'turn', 'fold', 'swipe', 'ebook', 'paper'],
    hint: 'Drag a corner, or tap an edge',
    knobs: const [
      RangeKnob.ms('duration', 'Turn', 620, min: 250, max: 1500),
      RangeKnob(
        'threshold',
        'Lets go at',
        0.3,
        min: 0.1,
        max: 0.7,
        decimals: 2,
      ),
    ],
    state: 'int _page = 0;',
    demo: (context, k) => Hold<int>(
      0,
      (context, page, set) => AspectRatio(
        aspectRatio: 0.76,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            boxShadow: [
              BoxShadow(
                color: Color(0x33000000),
                blurRadius: 18,
                offset: Offset(0, 8),
              ),
            ],
          ),
          child: PageCurl(
            key: const ValueKey('book'),
            itemCount: Prose.pages.length,
            index: page,
            onChanged: set,
            paperColor: _paper,
            duration: k.ms('duration'),
            threshold: k.number('threshold'),
            itemBuilder: (context, i) => FittedBox(
              fit: BoxFit.contain,
              child: SizedBox(
                width: 262,
                height: 262 / 0.76,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(26, 26, 26, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(
                          Prose.pages[i],
                          textScaler: TextScaler.noScaling,
                          style: _print(15.5),
                        ),
                      ),
                      Center(
                        child: Text(
                          '${i + 1}',
                          textScaler: TextScaler.noScaling,
                          style: _print(12),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
SizedBox(
  height: 420,
  child: PageCurl(
    itemCount: 12,
    index: _page,
    onChanged: (i) => setState(() => _page = i),
    duration: ${k.msCode('duration')},
    threshold: ${k.numCode('threshold', 2)},
    itemBuilder: (context, i) => Center(child: Text('Page \${i + 1}')),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      const corner = Alignment(0.9, 0.9);
      await s.path(
        'book',
        const [Offset(-90, -46), Offset(-70, -30)],
        at: corner,
        ms: 520,
        settle: 200,
      );
      await s.wait(700);
      await s.drag('book', const Offset(-190, -30), at: corner, ms: 760);
      await s.wait(900);
      await s.tap('book', at: const Alignment(0.88, 0.2));
      await s.wait(1000);
      await s.drag(
        'book',
        const Offset(190, -20),
        at: const Alignment(-0.88, 0.7),
        ms: 700,
      );
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'book-open',
    name: 'Book open',
    component: 'BookOpen',
    file: 'book_open',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The cover swings over on its spine with a few leaves chasing it, and the spread slides into the middle.',
    approach: 'Cover and leaves share the left edge as their hinge and read the same timeline a little later each. Whichever side of upright a sheet is on decides both its face and its place in the pile.',
    apis: ['Matrix4', 'AnimationController', 'Interval', 'Stack'],
    performance:
        'Transforms only. The page is cached behind a repaint boundary.',
    accessibility: 'A button that reports whether it is expanded. The page is hidden from screen readers until the book is open.',
    keywords: ['cover', 'start reading', 'spine', '3d', 'spread'],
    hint: 'Tap the book',
    knobs: const [
      RangeKnob.ms('duration', 'Opening', 1250, min: 500, max: 2600),
      RangeKnob('leaves', 'Loose leaves', 3, min: 0, max: 6),
      RangeKnob('thickness', 'Thickness', 7, min: 3, max: 14, unit: ' px'),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, open, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: BookOpen(
          open: open,
          onTap: () => set(!open),
          semanticLabel: 'The Salt Road',
          leaves: k.number('leaves').round(),
          thickness: k.number('thickness'),
          duration: k.ms('duration'),
          cover: const BookCover(0, radius: 0),
          leftPage: Center(
            child: Text(
              'For anyone\nwho kept their\nplace',
              textAlign: TextAlign.center,
              textScaler: TextScaler.noScaling,
              style: _print(12).copyWith(fontStyle: FontStyle.italic),
            ),
          ),
          page: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 14, 8),
            child: Text(
              'One\n\nThe road ran along the salt pans, white on both sides, so that walking it felt like crossing a page.',
              textScaler: TextScaler.noScaling,
              style: _print(11.5),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
BookOpen(
  open: _open,
  onTap: () => setState(() => _open = !_open),
  leaves: ${k.numCode('leaves')},
  thickness: ${k.numCode('thickness')},
  duration: ${k.msCode('duration')},
  cover: const ColoredBox(color: Color(0xFF21405B)),
  page: const Center(child: Text('Chapter one')),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(BookOpen);
      await s.wait(2100);
      await s.tap(BookOpen);
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'highlight-text',
    name: 'Highlighter',
    component: 'HighlightText',
    file: 'highlight_text',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Hold and drag across a sentence to ink it. Marks added from elsewhere sweep in line by line; removed ones are wiped away.',
    approach: 'Text layout gives the rectangles of each marked line. One running length of ink is spent along them in reading order, so a mark over three lines is a single stroke. Selections grow by whole words.',
    apis: ['TextPainter', 'Ticker', 'GestureDetector', 'CustomPainter'],
    performance: 'The ticker runs only while ink is moving. Layout is reused between frames.',
    accessibility: 'Reads the full text, then the marked passages. Offer a menu as well where marking matters, since holding and dragging is not possible for everyone.',
    keywords: ['annotate', 'select', 'marker', 'note', 'quote', 'pen'],
    hint: 'Hold a word, then drag. Tap ink to remove it',
    knobs: const [
      ColorKnob('color', 'Ink', Color(0xFFFFD84D)),
      RangeKnob('opacity', 'Strength', 0.55, min: 0.2, max: 0.9, decimals: 2),
      RangeKnob('speed', 'Pen speed', 900, min: 300, max: 2400, unit: ' px/s'),
    ],
    state: 'List<TextMark> _marks = [];',
    demo: (context, k) => Hold<List<TextMark>>(
      const [],
      (context, marks, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              HighlightText(
                key: const ValueKey('prose'),
                text: Prose.orchard,
                marks: marks,
                onMark: (m) => set([...marks, m]),
                onMarkTap: (m) => set([...marks]..remove(m)),
                penColor: k.color('color'),
                opacity: k.number('opacity'),
                speed: k.number('speed'),
                style: Prose.style(context, 18),
              ),
              const SizedBox(height: 14),
              TextButton(
                onPressed: () => set(
                  marks.isEmpty
                      ? [TextMark(32, 119, k.color('color'))]
                      : const [],
                ),
                child: Text(marks.isEmpty ? 'Show a mark' : 'Clear'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
HighlightText(
  text: 'Hold a word, then drag to mark a passage.',
  marks: _marks,
  onMark: (m) => setState(() => _marks = [..._marks, m]),
  onMarkTap: (m) => setState(() => _marks = [..._marks]..remove(m)),
  penColor: ${k.colorCode('color')},
  opacity: ${k.numCode('opacity', 2)},
  speed: ${k.numCode('speed')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Show a mark');
      await s.wait(1700);
      await s.tap('Clear');
      await s.wait(900);
      // Long enough for the press to be recognised before the finger moves.
      await s.path(
        'prose',
        const [Offset.zero, Offset(150, 2), Offset(170, 28)],
        at: const Alignment(-0.8, -0.86),
        ms: 620,
        settle: 200,
      );
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'read-along',
    name: 'Read along',
    component: 'ReadAlongText',
    file: 'read_along_text',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A soft bar glides from word to word as a voice reads. The current sentence stays in full ink and the page keeps up.',
    approach: 'Word boxes come from text layout, so the bar slides within a line and, at a line break, closes at one end while it opens at the next. If the reader scrolls by hand, following pauses for a few words.',
    apis: [
      'TextPainter',
      'AnimationController',
      'ScrollController',
      'TextSpan',
    ],
    performance: 'Moving the bar only repaints. Text is rebuilt when the sentence changes, not on every word.',
    accessibility: 'Read as one plain text, so a screen reader is not interrupted word by word.',
    keywords: ['audiobook', 'narration', 'tts', 'karaoke', 'listen', 'voice'],
    hint: 'Press play, or tap a word',
    knobs: const [
      RangeKnob.ms('duration', 'Glide', 190, min: 60, max: 400),
      RangeKnob('dim', 'Other sentences', 0.42, min: 0.2, max: 1, decimals: 2),
    ],
    state: 'int? _word;',
    demo: (context, k) => _Narrator(k: k),
    code: (k) =>
        '''
ReadAlongText(
  text: 'Tap a word. The bar glides to it from the last one.',
  word: _word,
  onWordTap: (i) => setState(() => _word = i),
  height: 180,
  dim: ${k.numCode('dim', 2)},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Play');
      await s.wait(6400);
      await s.tap('Pause');
      await s.wait(500);
    },
  ),
  MotionEntry(
    id: 'reflow-text',
    name: 'Type reflow',
    component: 'ReflowText',
    file: 'reflow_text',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Change the type size and every word walks to its new place, so you never lose the line you were on.',
    approach: 'The paragraph is laid out once for the new style, and each word is given its old and new position. Words are drawn separately and scaled from their old size. Changing again midway starts from where the words are now.',
    apis: ['TextPainter', 'AnimationController', 'CustomPainter', 'Interval'],
    performance: 'One layout per change and no layout per frame. Made for paragraphs rather than whole chapters.',
    accessibility: 'Read as one text. Respects the system text size. With reduced motion the new layout appears at once.',
    keywords: ['font size', 'line height', 'settings', 'typography', 'resize'],
    hint: 'Move the slider',
    knobs: const [
      RangeKnob.ms('duration', 'Movement', 520, min: 200, max: 1400),
      RangeKnob('stagger', 'Trailing', 0.25, min: 0, max: 0.7, decimals: 2),
    ],
    state: 'double _size = 17;',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    demo: (context, k) => Hold<double>(
      15,
      (context, size, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          height: 330,
          child: Column(
            children: [
              Expanded(
                child: ClipRect(
                  child: SingleChildScrollView(
                    child: ReflowText(
                      Prose.orchard,
                      style: Prose.style(context, size),
                      duration: k.ms('duration'),
                      stagger: k.number('stagger'),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.center,
                children: [
                  for (final (label, value) in const [
                    ('Small', 15.0),
                    ('Medium', 18.0),
                    ('Large', 22.0),
                  ])
                    TextButton(
                      onPressed: () => set(value),
                      child: Text(
                        label,
                        style: TextStyle(
                          fontWeight: size == value
                              ? FontWeight.w800
                              : FontWeight.w500,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    ReflowText(
      'Every word walks to its new place.',
      style: TextStyle(fontSize: _size, height: 1.5),
      duration: ${k.msCode('duration')},
      stagger: ${k.numCode('stagger', 2)},
    ),
    Slider(
      value: _size,
      min: 14,
      max: 30,
      divisions: 8,
      onChanged: (v) => setState(() => _size = v),
    ),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Large');
      await s.wait(1200);
      await s.tap('Small');
      await s.wait(1000);
      await s.tap('Medium');
      await s.wait(220);
      await s.tap('Large');
      await s.wait(900);
      await s.tap('Small');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'chapter-scrubber',
    name: 'Chapter scrubber',
    component: 'ChapterScrubber',
    file: 'chapter_scrubber',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'The whole book on one line, each chapter as long as it really is. Under your finger it swells and names the chapter.',
    approach: 'One spring raises the swell and another carries the position. The painter bends each chapter around a bell curve centred on the finger, so neighbours lean in instead of stepping.',
    apis: [
      'SpringBuilder',
      'CustomPainter',
      'AnimatedSwitcher',
      'GestureDetector',
    ],
    performance: 'One painter, a single repaint per frame while held.',
    accessibility: 'A slider that reads out the chapter and percentage, moving five percent per step.',
    keywords: ['progress', 'seek', 'contents', 'timeline', 'slider'],
    hint: 'Drag along the line',
    knobs: const [
      RangeKnob('swell', 'Swell', 22, min: 0, max: 40, unit: ' px'),
      RangeKnob('bar', 'Line', 8, min: 4, max: 16, unit: ' px'),
      RangeKnob('gap', 'Gap', 3, min: 1, max: 8, unit: ' px'),
    ],
    state: 'double _position = 0.2;',
    demo: (context, k) => Hold<double>(
      0.18,
      (context, position, set) => Sheet(
        child: ChapterScrubber(
          chapters: _chapters,
          position: position,
          onChanged: set,
          swell: k.number('swell'),
          barHeight: k.number('bar'),
          gap: k.number('gap'),
          titleStyle: const TextStyle(fontFamily: 'Literata', fontSize: 17),
        ),
      ),
    ),
    code: (k) =>
        '''
ChapterScrubber(
  chapters: const [
    ChapterSpan('The gate', 14),
    ChapterSpan('Lower rows', 22),
    ChapterSpan('Frost', 12),
  ],
  position: _position,
  onChanged: (p) => setState(() => _position = p),
  swell: ${k.numCode('swell')},
  barHeight: ${k.numCode('bar')},
  gap: ${k.numCode('gap')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.path(
        ChapterScrubber,
        const [Offset(150, 0), Offset(70, 0), Offset(200, 0)],
        at: const Alignment(-0.64, 0.5),
        ms: 1100,
        settle: 300,
      );
      await s.wait(900);
    },
  ),
];

/// Stands in for a voice: names the next word on a steady beat.
class _Narrator extends StatefulWidget {
  const _Narrator({required this.k});
  final KnobValues k;

  @override
  State<_Narrator> createState() => _NarratorState();
}

class _NarratorState extends State<_Narrator>
    with SingleTickerProviderStateMixin {
  static final _text = '${Prose.pages[0]} ${Prose.pages[1]}'.replaceAll(
    '\n\n',
    ' ',
  );
  static final _count = _text.split(RegExp(r'\s+')).length;
  late final AnimationController _voice = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: 230 * _count),
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void dispose() {
    _voice.dispose();
    super.dispose();
  }

  void _toggle() => setState(() {
    if (_voice.isAnimating) {
      _voice.stop();
    } else {
      _voice.forward(from: _voice.isCompleted ? 0 : null);
    }
  });

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _voice,
    builder: (context, _) {
      final v = _voice.value;
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ReadAlongText(
                text: _text,
                word: v == 0 || v == 1
                    ? null
                    : (v * _count).floor().clamp(0, _count - 1),
                height: 230,
                style: Prose.style(context, 19),
                dim: widget.k.number('dim'),
                duration: widget.k.ms('duration'),
                onWordTap: (i) =>
                    setState(() => _voice.value = (i + 0.01) / _count),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: _toggle,
                child: Text(_voice.isAnimating ? 'Pause' : 'Play'),
              ),
            ],
          ),
        ),
      );
    },
  );
}
