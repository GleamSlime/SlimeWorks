import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.weather;

final List<MotionEntry> weatherEntries = [
  MotionEntry(
    id: 'weather-scene',
    name: 'Weather scene',
    component: 'WeatherScene',
    file: 'weather_scene',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Clear sky clouds over, rain sets in, a storm glows in the distance. One sky, never a cut.',
    approach: 'Weather is seven numbers: cover, gloom, rain, snow, storm, night and wind. Changing condition eases them all, and each cloud and drop reads its own share, so weather builds up instead of cross-fading. Drops are pure functions of time and need no memory.',
    apis: ['Ticker', 'Canvas.drawRawPoints', 'ValuesBuilder', 'LinearGradient'],
    performance: 'All rain is two draw calls and all snow three. It repaints the full area each frame, so keep one per screen.',
    accessibility: 'Names the condition. Reduced motion holds the sky still. Lightning is a soft glow every six seconds, far below flash limits, and can be turned off.',
    keywords: [
      'rain',
      'snow',
      'cloud',
      'sun',
      'storm',
      'sky',
      'forecast',
      'night',
    ],
    hint: 'Change the weather',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('wind', 'Wind', 0.3, min: -1, max: 1, decimals: 2),
      RangeKnob('intensity', 'Intensity', 1, min: 0.1, max: 1, decimals: 2),
      SwitchKnob('night', 'Night'),
    ],
    state: 'WeatherKind _weather = WeatherKind.clear;',
    demo: (context, k) => Hold(
      WeatherKind.clear,
      (context, kind, set) => WeatherScene(
        kind: kind,
        wind: k.number('wind'),
        intensity: k.number('intensity'),
        night: k.flag('night'),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Spacer(),
                Text(
                  switch (kind) {
                    WeatherKind.clear => '24°',
                    WeatherKind.cloudy => '19°',
                    WeatherKind.rain => '14°',
                    WeatherKind.snow => '-3°',
                    WeatherKind.storm => '16°',
                  },
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 72,
                    height: 1,
                    letterSpacing: -4,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    for (final (w, icon) in const [
                      (WeatherKind.clear, Icons.wb_sunny_rounded),
                      (WeatherKind.cloudy, Icons.cloud_rounded),
                      (WeatherKind.rain, Icons.water_drop_rounded),
                      (WeatherKind.snow, Icons.ac_unit_rounded),
                      (WeatherKind.storm, Icons.bolt_rounded),
                    ])
                      IconButton(
                        tooltip: w.name,
                        isSelected: w == kind,
                        onPressed: () => set(w),
                        style: IconButton.styleFrom(
                          backgroundColor: w == kind
                              ? Colors.white
                              : const Color(0x40122033),
                          foregroundColor: w == kind
                              ? const Color(0xFF1B3A5C)
                              : Colors.white,
                        ),
                        icon: Icon(icon),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _weather = WeatherKind.rain),
  child: WeatherScene(
    kind: _weather,
    wind: ${k.numCode('wind', 2)},
    intensity: ${k.numCode('intensity', 2)},
    night: ${k.flag('night')},
  ),
)''',
    script: (s) async {
      await s.wait(900);
      await s.tap(Icons.water_drop_rounded);
      await s.wait(2900);
      await s.tap(Icons.ac_unit_rounded);
      await s.wait(2700);
      await s.tap(Icons.wb_sunny_rounded);
      await s.wait(1900);
    },
  ),
  MotionEntry(
    id: 'sun-arc',
    name: 'Sun arc',
    component: 'SunArc',
    file: 'sun_arc',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Drag the sun across the day. The sky warms at the edges, clears at noon and goes dark once it has set.',
    approach: 'Everything is a function of the sun\'s height: three gradients are sampled at that height for the upper sky, lower sky and land. The horizon is painted over the sun, so it really goes down behind it. While dragged, the tween shortens to follow the finger.',
    apis: [
      'TweenAnimationBuilder',
      'SpringBuilder',
      'CustomPainter',
      'LinearGradient',
    ],
    performance: 'One painter that repaints only while the sun moves.',
    accessibility:
        'A slider in steps of a tenth, reported as a share of daylight.',
    keywords: ['sunrise', 'sunset', 'day', 'golden hour', 'time', 'sky'],
    hint: 'Drag the sun',
    knobs: const [
      RangeKnob('sun', 'Sun size', 34, min: 20, max: 56, unit: ' px'),
      RangeKnob.ms('duration', 'Travel', 1400, min: 400, max: 4000),
      RangeKnob('height', 'Height', 250, min: 180, max: 270, unit: ' px'),
    ],
    state: 'double _sun = 0.2;',
    demo: (context, k) => Hold(
      0.02,
      (context, at, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(28),
            child: SunArc(
              position: at,
              onChanged: set,
              sunSize: k.number('sun'),
              duration: k.ms('duration'),
              height: k.number('height'),
              startLabel: '05:12',
              endLabel: '21:38',
            ),
          ),
          const SizedBox(height: 18),
          FilledButton.tonal(
            key: const ValueKey('noon'),
            onPressed: () => set(at > 0.4 && at < 0.6 ? 1.1 : 0.5),
            child: Text(at > 0.4 && at < 0.6 ? 'Go to night' : 'Go to noon'),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
SunArc(
  position: _sun,
  onChanged: (p) => setState(() => _sun = p),
  sunSize: ${k.numCode('sun')},
  duration: ${k.msCode('duration')},
  height: ${k.numCode('height')},
  startLabel: '05:12',
  endLabel: '21:38',
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('noon');
      await s.wait(1700);
      await s.path(
        const Offset(180, 110),
        const [Offset(-90, 60), Offset(40, 0), Offset(136, 90)],
        ms: 1000,
        settle: 200,
      );
      await s.wait(700);
      await s.tap('noon');
      await s.wait(1600);
    },
  ),
  MotionEntry(
    id: 'wind-field',
    name: 'Wind field',
    component: 'WindField',
    file: 'wind_field',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Streaks ride an invisible current. Turn the wind and they curve round to follow it.',
    approach: 'Each streak is moved through a flow made of two crossing sine waves and keeps its last few positions as a tail. Because the tail is real history, a change of direction shows up as a bend. Segments are sorted by opacity and drawn in seven batches.',
    apis: ['Ticker', 'Canvas.drawRawPoints', 'Float32List', 'LayoutBuilder'],
    performance: 'At most seven draw calls for any number of streaks. Memory grows with count times trail.',
    accessibility:
        'Reports strength as a percentage. Reduced motion shows still streaks.',
    keywords: ['particles', 'flow', 'air', 'breeze', 'stream', 'vector'],
    hint: 'Turn the wind',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('speed', 'Speed', 0.45, min: 0, max: 1, decimals: 2),
      RangeKnob('turbulence', 'Turbulence', 0.5, min: 0, max: 1, decimals: 2),
      RangeKnob('count', 'Streaks', 130, min: 30, max: 260),
    ],
    state: 'double _direction = 20;',
    demo: (context, k) => Hold(
      15.0,
      (context, direction, set) => ColoredBox(
        color: const Color(0xFF1F5380),
        child: WindField(
          direction: direction,
          speed: k.number('speed'),
          turbulence: k.number('turbulence'),
          count: k.number('count').round(),
          color: const Color(0xFFD9F0FF),
          child: Align(
            alignment: const Alignment(0, 0.88),
            child: IconButton.filled(
              tooltip: 'Turn the wind',
              iconSize: 30,
              onPressed: () => set((direction + 110) % 360),
              style: IconButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF1F5380),
              ),
              icon: SpringBuilder(
                value: direction,
                builder: (context, d, child) =>
                    Transform.rotate(angle: d * 3.14159 / 180, child: child),
                child: const Icon(Icons.arrow_forward_rounded),
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _direction += 90),
  child: ColoredBox(
    color: const Color(0xFF1F5380),
    child: WindField(
      direction: _direction,
      speed: ${k.numCode('speed', 2)},
      turbulence: ${k.numCode('turbulence', 2)},
      count: ${k.numCode('count')},
    ),
  ),
)''',
    script: (s) async {
      await s.wait(1800);
      await s.tap(IconButton);
      await s.wait(2200);
      await s.tap(IconButton);
      await s.wait(2000);
    },
  ),
];
