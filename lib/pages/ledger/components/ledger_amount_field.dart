import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';

/// 金额输入：大号，只允许数字和一个小数点。
///
/// 前缀符号跟着类型走——转账两侧都是钱在动，给它 +/- 就是把搬运读成消费。
/// 右边那颗眼睛是“这一笔的金额在列表里打码”，不是表单里的显示开关。
class LedgerAmountField extends StatelessWidget {
  const LedgerAmountField({
    super.key,
    required this.controller,
    required this.txType,
    required this.invalid,
    required this.hidden,
    required this.onChanged,
    required this.onToggleHidden,
  });

  final TextEditingController controller;
  final String txType;
  final bool invalid;
  final bool hidden;
  final VoidCallback onChanged;
  final VoidCallback onToggleHidden;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final income = txType == kLedgerTxTypeIncome;
    final plain = txType == kLedgerTxTypeTransfer || txType == kLedgerTxTypeBalance;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace12),
      decoration: BoxDecoration(
        color: s.surfaceSunken,
        borderRadius: m.radius12,
        border: Border.all(color: invalid ? s.danger.color : s.hairline),
      ),
      child: Row(
        // 货币符号与金额按字形基线对齐；内部输入框不再继承表单的垂直 padding。
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: <Widget>[
          Text(
            plain ? '¥' : (income ? '+¥' : '-¥'),
            style: AppTextStyles.metric(context).copyWith(
              color: income ? s.success.color : s.textSecondary,
              fontSize: m.fontSize20,
            ),
          ),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: AppTextField(
              key: const ValueKey('ledger-amount-field'),
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: <TextInputFormatter>[
                FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d{0,2}')),
              ],
              textAlign: TextAlign.start,
              style: AppTextStyles.metric(context),
              onChanged: (_) => onChanged(),
              decoration: InputDecoration(
                isCollapsed: true,
                isDense: true,
                contentPadding: EdgeInsets.zero,
                filled: false,
                // 外层灰色容器已承载边界；各状态都不能再画一层聚焦/错误描边。
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                disabledBorder: InputBorder.none,
                errorBorder: InputBorder.none,
                focusedErrorBorder: InputBorder.none,
                hintText: txType == kLedgerTxTypeBalance ? '调整后的余额' : '0.00',
                errorText: invalid ? '金额要大于 0' : null,
                errorStyle: AppTextStyles.caption(context).copyWith(color: s.danger.color),
              ),
            ),
          ),
          ToolIconButton(
            icon: hidden ? StrokeIcons.visibilityOff : StrokeIcons.visibility,
            tooltip: hidden ? '取消隐藏金额' : '在列表里隐藏这笔金额',
            onPressed: onToggleHidden,
          ),
        ],
      ),
    );
  }
}
