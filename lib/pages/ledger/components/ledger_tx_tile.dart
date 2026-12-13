import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/pages/ledger/components/ledger_shared.dart';
import 'package:slime_works/pages/ledger/components/ledger_tx_row_layout.dart';
import 'package:slime_works/pages/ledger/models/ledger_models.dart';

/// 一天流水的白色分组卡片；真实列表与首屏骨架共用内边距和材质。
class LedgerDayGroupCard extends StatelessWidget {
  const LedgerDayGroupCard({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppCard(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace16,
        vertical: m.kSpace6,
      ),
      child: Column(children: children),
    );
  }
}

/// 一笔流水的行。点进去改，长按删——和主流记账 App 的手势一致。
class LedgerTxTile extends StatelessWidget {
  const LedgerTxTile({
    super.key,
    required this.tx,
    this.onTap,
    this.onLongPress,
    this.trailing,
  });

  final LedgerTx tx;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 待确认队列在这里放"入账/忽略"两个按钮
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    // 转账读的是"从哪到哪"，不是"花了多少"，所以副标题不走类别那一套
    final subtitle = tx.isTransfer
        ? '${tx.accountName.isEmpty ? '转出' : tx.accountName}'
              ' → ${tx.destAccountName.isEmpty ? '转入' : tx.destAccountName}'
        : <String>[
            if (tx.categoryName.isNotEmpty) tx.categoryName,
            if (tx.timeLabel.isNotEmpty) tx.timeLabel,
            if (tx.accountName.isNotEmpty) tx.accountName,
          ].join(' · ');

    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: m.radius8,
      child: LedgerTxRowLayout(
        leading: LedgerIconBadge(iconKey: tx.categoryIcon, income: tx.isIncome),
        title: Row(
          children: <Widget>[
            Flexible(
              child: LedgerRowText(
                tx.merchant.isEmpty
                    ? (tx.note.isEmpty ? '未命名' : tx.note)
                    : tx.merchant,
                style: AppTextStyles.rowTitle(context),
              ),
            ),
            if (tx.isTransfer) ...<Widget>[
              SizedBox(width: m.kSpace4),
              DrawIcon(
                StrokeIcons.exchange,
                size: m.iconSize12,
                color: s.info.color,
                semanticLabel: '转账',
              ),
            ],
            if (tx.fromEmail) ...<Widget>[
              SizedBox(width: m.kSpace4),
              DrawIcon(
                StrokeIcons.mail,
                size: m.iconSize12,
                color: s.info.color,
                semanticLabel: '来自邮件账单',
              ),
            ],
            if (tx.isPending) ...<Widget>[
              SizedBox(width: m.kSpace4),
              DrawIcon(
                StrokeIcons.pending,
                size: m.iconSize12,
                color: s.warning.color,
                semanticLabel: '待确认',
              ),
            ],
          ],
        ),
        subtitle: tx.tagNames.isEmpty && subtitle.isEmpty
            // 商户为空的邮件行不留一行空白
            ? const SizedBox.shrink()
            : Row(
                children: <Widget>[
                  if (subtitle.isNotEmpty) ...<Widget>[
                    Flexible(
                      child: LedgerRowText(
                        subtitle,
                        style: AppTextStyles.caption(context),
                      ),
                    ),
                  ],
                  for (final tag in tx.tagNames.take(2)) ...<Widget>[
                    SizedBox(width: m.kSpace6),
                    LedgerTagChip(label: tag),
                  ],
                  if (tx.tagNames.length > 2)
                    Padding(
                      padding: EdgeInsets.only(left: m.kSpace4),
                      child: Text(
                        '+${tx.tagNames.length - 2}',
                        style: AppTextStyles.caption(context),
                      ),
                    ),
                ],
              ),
        trailing:
            trailing ??
            (tx.isTransfer || tx.isBalanceAdjust
                // 搬运的钱没有方向：给个 +/- 就变成"这笔花了 5000"，读的人只会算错账
                ? LedgerAmountText(
                    amount: tx.amount,
                    income: false,
                    signed: false,
                  )
                : LedgerAmountText(amount: tx.amount, income: tx.isIncome)),
      ),
    );
  }
}
