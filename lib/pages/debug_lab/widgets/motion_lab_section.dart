import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';

/// 主题与动画演示：动画时长切换和 disableAnimations 开关。
class MotionLabSection extends StatefulWidget {
  const MotionLabSection({super.key});

  @override
  State<MotionLabSection> createState() => _MotionLabSectionState();
}

class _MotionLabSectionState extends State<MotionLabSection> {
  static const List<Duration> _durations = <Duration>[
    AppMotion.fast,
    AppMotion.base,
    AppMotion.slow,
  ];

  int _durationIndex = 1;
  bool _disableAnimations = false;
  bool _shifted = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final duration = _durations[_durationIndex];
    final effectiveDuration = _disableAnimations ? Duration.zero : duration;
    final media = MediaQuery.of(context);
    return LabPageBody(
      children: [
        LabCard(
          title: '动画时长',
          subtitle: 'AppMotion.fast / base / slow',
          children: [
            AppPillTabBar(
              selectedIndex: _durationIndex,
              onSelected: (index) => setState(() => _durationIndex = index),
              items: const <AppTabItem>[
                AppTabItem(label: '快 fast'),
                AppTabItem(label: '标准 base'),
                AppTabItem(label: '慢 slow'),
              ],
            ),
            SizedBox(height: m.kSpace12),
            LabPreviewBox(
              height: scaleW(56),
              padding: EdgeInsets.all(m.kSpace8),
              child: AnimatedAlign(
                duration: effectiveDuration,
                curve: AppMotion.standard,
                alignment:
                    _shifted ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(
                  width: scaleW(32),
                  height: scaleW(32),
                  decoration: BoxDecoration(
                    color: s.accent,
                    borderRadius: m.radius8,
                  ),
                ),
              ),
            ),
            SizedBox(height: m.kSpace12),
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              children: [
                LabAction(
                  buttonKey: const ValueKey('lab-motion-toggle'),
                  label: '播放 / 复位',
                  method: 'AnimatedAlign(duration)',
                  onPressed: () => setState(() => _shifted = !_shifted),
                ),
                Padding(
                  padding: EdgeInsets.only(top: m.kSpace8),
                  child: Text(
                    '当前时长：${effectiveDuration.inMilliseconds}ms',
                    key: const ValueKey('lab-motion-duration-label'),
                    style: AppTextStyles.caption(context),
                  ),
                ),
              ],
            ),
          ],
        ),
        LabCard(
          title: '动画开关',
          subtitle: 'MediaQuery.disableAnimations',
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '禁用动画（disableAnimations）',
                        style: AppTextStyles.rowTitle(context),
                      ),
                      SizedBox(height: m.kSpace2),
                      Text(
                        '仅覆盖本页预览子树，不修改系统设置',
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                  ),
                ),
                AppSwitch(
                  key: const ValueKey('lab-disable-animations'),
                  value: _disableAnimations,
                  onChanged: (value) =>
                      setState(() => _disableAnimations = value),
                ),
              ],
            ),
            SizedBox(height: m.kSpace12),
            MediaQuery(
              data: media.copyWith(disableAnimations: _disableAnimations),
              child: Builder(
                builder: (previewContext) {
                  final disabled =
                      MediaQuery.maybeDisableAnimationsOf(previewContext) ??
                      false;
                  return LabPreviewBox(
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '子树 disableAnimations = $disabled',
                            key: const ValueKey('lab-disable-state-label'),
                            style: AppTextStyles.body(previewContext),
                          ),
                        ),
                        AnimatedContainer(
                          duration: _disableAnimations
                              ? Duration.zero
                              : AppMotion.fast,
                          width: scaleW(28),
                          height: scaleW(28),
                          decoration: BoxDecoration(
                            color: disabled ? s.neutral.color : s.accent,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            SizedBox(height: m.kSpace8),
            Text(
              'MediaQuery.copyWith(disableAnimations: ...)',
              style: AppTextStyles.caption(context).copyWith(
                color: s.textTertiary,
                fontSize: m.fontSize10,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
