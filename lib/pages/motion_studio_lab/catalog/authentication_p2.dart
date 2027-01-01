part of 'authentication.dart';

final List<MotionEntry> _authenticationEntriesP2 = [
  MotionEntry(
    id: 'social-login',
    name: 'Social login row',
    component: 'SocialLoginRow',
    file: 'social_login_row',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'The provider you tap grows to claim the whole row and states what is happening. The others step aside.',
    approach: 'Buttons are AnimatedPositioned inside a Stack, with positions computed from the selected index. The chosen button is painted last so it can sweep over its neighbours, and its label fades in once there is room.',
    apis: [
      'AnimatedPositioned',
      'AnimatedContainer',
      'AnimatedSize',
      'LayoutBuilder',
    ],
    performance: 'Three or four implicitly animated boxes. Nothing runs while the row is at rest.',
    accessibility: 'Each button is announced by provider name. Hidden providers stop accepting taps. Tapping the open pill cancels.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['oauth', 'provider', 'google', 'apple'],
    hint: 'Tap a provider, then tap again to cancel',
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 520, max: 1500),
      RangeKnob('radius', 'Corner radius', 16, min: 4, max: 28, unit: ' px'),
    ],
    state: 'int? _provider;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, selected, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Continue with',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            SocialLoginRow(
              duration: k.ms('duration'),
              radius: k.number('radius'),
              selected: selected,
              onSelected: set,
              providers: const [
                SocialProvider(
                  name: 'Apple',
                  icon: Icon(Icons.apple_rounded),
                  color: Color(0xFF14171F),
                ),
                SocialProvider(
                  name: 'Facebook',
                  icon: Icon(Icons.facebook_rounded),
                  color: Color(0xFF1B6FE4),
                ),
                SocialProvider(
                  name: 'Discord',
                  icon: Icon(Icons.discord_rounded),
                  color: Color(0xFF5561E8),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
SocialLoginRow(
  selected: _provider,
  onSelected: (index) => setState(() => _provider = index),
  duration: ${k.msCode('duration')},
  radius: ${k.numCode('radius')},
  providers: const [
    SocialProvider(
      name: 'Apple',
      icon: Icon(Icons.apple_rounded),
      color: Color(0xFF14171F),
    ),
    SocialProvider(
      name: 'Facebook',
      icon: Icon(Icons.facebook_rounded),
      color: Color(0xFF1B6FE4),
    ),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(Icons.facebook_rounded);
      await s.wait(1300);
      await s.tap(Icons.facebook_rounded);
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'forgot-password-envelope',
    name: 'Envelope send',
    component: 'EnvelopeSend',
    file: 'envelope_send',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A reset form folds into an envelope, the flap closes, and it flies off to make room for the confirmation.',
    approach: 'One controller, seven intervals: fold, appear, close, crouch, fly, clear, arrive. The crouch before take-off is what gives the envelope weight. The envelope itself is drawn, so it takes your brand colour.',
    apis: ['AnimationController', 'Interval', 'CustomPainter', 'Transform'],
    performance: 'The form is scaled, not resized, so it never relayouts mid-flight. Opacity layers exist only while they are partly transparent.',
    accessibility: 'Reduced motion swaps straight to the confirmation, which is a live region either way. The form leaves the focus tree as soon as it is sent.',
    keywords: ['forgot password', 'magic link', 'email', 'reset'],
    hint: 'Send the link',
    knobs: const [
      RangeKnob.ms('duration', 'Sequence', 2100, min: 900, max: 4000),
      ColorKnob('envelope', 'Envelope', Color(0xFF5B4FE0)),
    ],
    state: 'bool _sent = false;',
    demo: (context, k) => Hold(
      false,
      (context, sent, set) => EnvelopeSend(
        key: ValueKey(k.ms('duration')),
        sent: sent,
        duration: k.ms('duration'),
        envelopeColor: k.color('envelope'),
        form: Sheet(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Forgot your password?',
                style: TextStyle(
                  fontSize: 21,
                  letterSpacing: -0.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 4),
              const Text('We will email you a link to set a new one.'),
              const SizedBox(height: 16),
              const PlainField('Email', icon: Icons.alternate_email_rounded),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => set(true),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50),
                ),
                child: const Text('Send link'),
              ),
            ],
          ),
        ),
        confirmation: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Check your inbox',
              style: TextStyle(
                fontSize: 26,
                letterSpacing: -0.7,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            const Text('The link works for 15 minutes.'),
            const SizedBox(height: 14),
            TextButton(
              onPressed: () => set(false),
              child: const Text('Use a different address'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
EnvelopeSend(
  sent: _sent,
  duration: ${k.msCode('duration')},
  envelopeColor: ${k.colorCode('envelope')},
  form: FilledButton(
    onPressed: () => setState(() => _sent = true),
    child: const Text('Send link'),
  ),
  confirmation: const Text('Check your inbox'),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Send link');
      await s.wait(3000);
    },
  ),
  MotionEntry(
    id: 'onboarding-parallax',
    name: 'Onboarding parallax',
    component: 'OnboardingPager',
    file: 'onboarding_pager',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Illustrations come apart in depth as you swipe, while background, dots and copy blend between pages.',
    approach: 'Everything is a function of PageController.page. Each layer multiplies the page offset by its own depth, so the illustration separates under the finger and reassembles when the page lands.',
    apis: [
      'PageController',
      'AnimatedBuilder',
      'Transform.translate',
      'Color.lerp',
    ],
    performance: 'Only the visible pages listen to the controller. Give complex artwork a RepaintBoundary before passing it as a layer.',
    accessibility: 'Reduced motion removes the parallax and spin and jumps between pages from the button. The copy is ordinary text in reading order.',
    keywords: ['intro', 'walkthrough', 'illustration', 'pager'],
    hint: 'Swipe sideways or press Next',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Page duration', 700, min: 300, max: 1600),
      RangeKnob('depth', 'Depth', 1, min: 0, max: 2, decimals: 1),
    ],
    demo: (context, k) => OnboardingPager(
      pageDuration: k.ms('duration'),
      steps: [
        for (final (title, body, color, a, b, icon) in const [
          (
            'Find your people',
            'Join rooms that match what you are making this week.',
            Color(0xFFFFD9A8),
            Color(0xFFF0442E),
            Color(0xFF5B4FE0),
            Icons.people_alt_rounded,
          ),
          (
            'Share the messy part',
            'Post drafts early. Feedback lands while it still helps.',
            Color(0xFFC6E7DD),
            Color(0xFF0C7A69),
            Color(0xFFFFB02E),
            Icons.brush_rounded,
          ),
          (
            'Ship it together',
            'Set a date, bring a friend, and press the button.',
            Color(0xFFDAD5FF),
            Color(0xFF5B4FE0),
            Color(0xFFF0442E),
            Icons.rocket_launch_rounded,
          ),
        ])
          OnboardingStep(
            title: title,
            body: body,
            color: color,
            layers: [
              OnboardingLayer(
                depth: 0.15 * k.number('depth'),
                child: Container(
                  width: 168,
                  height: 168,
                  decoration: BoxDecoration(color: a, shape: BoxShape.circle),
                ),
              ),
              OnboardingLayer(
                depth: 0.6 * k.number('depth'),
                spin: 1.6,
                alignment: const Alignment(0.72, -0.75),
                child: Container(
                  width: 62,
                  height: 62,
                  decoration: BoxDecoration(
                    color: b,
                    borderRadius: BorderRadius.circular(18),
                  ),
                ),
              ),
              OnboardingLayer(
                depth: 0.9 * k.number('depth'),
                alignment: const Alignment(-0.78, 0.72),
                child: Container(
                  width: 34,
                  height: 34,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              OnboardingLayer(
                depth: 0.35 * k.number('depth'),
                spin: 0.4,
                child: Icon(icon, size: 82, color: Colors.white),
              ),
            ],
          ),
      ],
    ),
    code: (k) =>
        '''
OnboardingPager(
  pageDuration: ${k.msCode('duration')},
  onFinished: () {},
  steps: const [
    OnboardingStep(
      title: 'Find your people',
      body: 'Join rooms that match what you are making this week.',
      color: Color(0xFFFFD9A8),
      layers: [
        OnboardingLayer(depth: ${(0.15 * k.number('depth')).toStringAsFixed(2)}, child: CircleAvatar(radius: 84)),
        OnboardingLayer(depth: ${(0.6 * k.number('depth')).toStringAsFixed(2)}, spin: 1.6, child: Icon(Icons.star)),
      ],
    ),
    OnboardingStep(
      title: 'Share the messy part',
      body: 'Post drafts early.',
      color: Color(0xFFC6E7DD),
      layers: [OnboardingLayer(child: Icon(Icons.brush_rounded, size: 82))],
    ),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.drag(const Offset(310, 150), const Offset(-250, 0), ms: 900);
      await s.wait(900);
      await s.tap('Next');
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'aurora-background',
    name: 'Aurora background',
    component: 'AuroraBackground',
    file: 'aurora_background',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.explicit,
    summary: 'Soft coloured lights drift behind a sign-in screen in a loop with no visible seam.',
    approach: 'Each colour is a radial gradient whose centre follows a closed Lissajous path. Whole-number frequencies guarantee that the last frame equals the first.',
    apis: ['CustomPainter', 'RadialGradient', 'AnimationController.repeat'],
    performance: 'Gradients only, with no blur filter, so cost scales with area and not with a kernel. It sits behind its own RepaintBoundary.',
    accessibility: 'Reduced motion freezes the field at a composed frame. Check text contrast against your lightest light colour.',
    loops: true,
    fullBleed: true,
    keywords: ['gradient', 'mesh', 'backdrop'],
    knobs: const [
      RangeKnob.ms('period', 'Loop', 14000, min: 4000, max: 30000),
      RangeKnob('intensity', 'Intensity', 0.85, min: 0.2, max: 1, decimals: 2),
    ],
    demo: (context, k) => AuroraBackground(
      period: k.ms('period'),
      intensity: k.number('intensity'),
      child: const Align(
        alignment: Alignment.bottomLeft,
        child: Padding(
          padding: EdgeInsets.all(26),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Late nights,\ngood company.',
                style: TextStyle(
                  fontSize: 36,
                  height: 1.05,
                  letterSpacing: -1.2,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              SizedBox(height: 10),
              Text(
                'Sign in to join the room.',
                style: TextStyle(color: Colors.white, fontSize: 16),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
AuroraBackground(
  period: ${k.msCode('period')},
  intensity: ${k.numCode('intensity', 2)},
  colors: const [
    Color(0xFFFF7A59),
    Color(0xFFFFC46B),
    Color(0xFF5AA9E6),
    Color(0xFF7D6BF2),
  ],
  child: const Center(child: Text('Sign in')),
)''',
    script: (s) => s.wait(3400),
  ),
];
