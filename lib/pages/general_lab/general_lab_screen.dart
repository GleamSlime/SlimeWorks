import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';
import 'package:slime_works/pages/general_lab/experiments/content_resolve_experiment.dart';
import 'package:slime_works/pages/general_lab/experiments/run_card_experiment.dart';

/// 通用实验室：沉淀可复用的通用交互组件实验。
class GeneralLabScreen extends StatelessWidget {
  const GeneralLabScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return LabPageBody(
      children: [
        Text(
          '通用实验室',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize20,
            weight: FontWeight.w600,
            color: s.textPrimary,
            height: 1.3,
          ),
        ),
        SizedBox(height: m.kSpace4),
        Text(
          '可复用通用组件的交互实验场，每个实验对应一个可落地组件。',
          style: AppTextStyles.body(context),
        ),
        SizedBox(height: m.kSpace16),
        const ContentResolveExperiment(),
        SizedBox(height: m.kSpace16),
        const RunCardExperiment(),
      ],
    );
  }
}
