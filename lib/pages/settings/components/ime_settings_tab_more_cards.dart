part of 'ime_settings_tab.dart';

extension _ImeSettingsTabMoreCards on _ImeSettingsTabState {
  Widget _buildTermRow(
    BuildContext context,
    ImeUserTerm term, {
    required bool enabled,
  }) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final key = '${term.keyPinyin}|${term.text}';
    final busy = _busyTermKey == key;
    return Padding(
      key: ValueKey('ime-term-$key'),
      padding: EdgeInsets.symmetric(vertical: m.kSpace6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  term.text,
                  style: AppTextStyles.rowTitle(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  '${term.keyPinyin} · 频次 ${term.freq}'
                  '${term.lastUsedAt > 0 ? ' · ${formatUnixTime(term.lastUsedAt)}' : ''}',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          SizedBox(width: m.kSpace8),
          AnimatedButton(
            label: '置顶',
            icon: StrokeIcons.pushPin,
            variant: AnimatedButtonVariant.secondary,
            height: m.kSpace32,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace10,
              vertical: m.kSpace4,
            ),
            onTap: enabled && !busy ? () => _pinTerm(term) : null,
          ),
          SizedBox(width: m.kSpace6),
          AnimatedButton(
            label: '删除',
            variant: AnimatedButtonVariant.dangerTonal,
            height: m.kSpace32,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace10,
              vertical: m.kSpace4,
            ),
            onTap: enabled && !busy ? () => _deleteTerm(term) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildPersonalizationCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('键盘个性化', icon: StrokeIcons.palette),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Obx(() {
                final ready = _remoteReady;
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '节点在线联想',
                            style: AppTextStyles.rowTitle(context),
                          ),
                          SizedBox(height: m.kSpace2),
                          Text(
                            '异步获取节点补充候选，不阻塞本地打字；节点不支持或不可达时保持关闭。',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.textTertiary,
                              height: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    AppSwitch(
                      value: _ime.nodePredictEnabled.value,
                      onChanged: ready ? _ime.setNodePredictEnabled : null,
                    ),
                  ],
                );
              }),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Text('键盘皮肤', style: AppTextStyles.rowTitle(context)),
              SizedBox(height: m.kSpace8),
              Obx(
                () => Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: [
                    for (final option in ImeKeyboardSkin.values)
                      ChoiceChip(
                        label: Text(option.label),
                        selected: _ime.skin.value == option,
                        onSelected: (_) => _ime.setSkin(option),
                      ),
                  ],
                ),
              ),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Obx(
                () => Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('吉祥物互动', style: AppTextStyles.rowTitle(context)),
                          SizedBox(height: m.kSpace2),
                          Text(
                            '按键高亮、黑猫手势与爪印粒子等互动效果；关闭后仅保留静态图标。',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.textTertiary,
                              height: 1.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    AppSwitch(
                      value: _ime.mascotEnabled.value,
                      onChanged: _ime.setMascotEnabled,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildClipboardCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('剪切板', icon: StrokeIcons.contentCopy),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('剪切板历史', style: AppTextStyles.rowTitle(context)),
                        SizedBox(height: m.kSpace2),
                        Text(
                          '浏览当前节点的加密历史（文本 / 图片），支持内联解密预览、删除与清空。',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.textTertiary,
                            height: 1.6,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: m.kSpace8),
                  AnimatedButton(
                    label: '打开历史',
                    icon: StrokeIcons.history,
                    variant: AnimatedButtonVariant.secondary,
                    onTap: _openClipboardHistory,
                  ),
                ],
              ),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('保留策略', style: AppTextStyles.rowTitle(context)),
                        SizedBox(height: m.kSpace2),
                        if (_clipConfigError != null)
                          Text(
                            _clipConfigError!,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.warning.color,
                              height: 1.6,
                            ),
                          )
                        else
                          Text(
                            _clipConfig == null
                                ? '读取中…'
                                : '保留最近 ${_clipConfig!.maxItems} 条 / '
                                      '${_clipConfig!.retentionDays} 天（默认 100 条 / 7 天）',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.textTertiary,
                              height: 1.6,
                            ),
                          ),
                      ],
                    ),
                  ),
                  SizedBox(width: m.kSpace8),
                  AnimatedButton(
                    label: '编辑策略',
                    icon: StrokeIcons.tune,
                    variant: AnimatedButtonVariant.secondary,
                    loading: _savingClipConfig,
                    onTap: !_savingClipConfig ? _openClipConfigDialog : null,
                  ),
                ],
              ),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Obx(
                () => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: m.kSpace8,
                            runSpacing: m.kSpace4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '实时剪切板',
                                style: AppTextStyles.rowTitle(context),
                              ),
                              StatusChip(
                                label: !_clipboard.realtimeSupported
                                    ? '仅桌面端支持'
                                    : (_clipboard.realtimeBridgeAvailable.value
                                          ? '可用'
                                          : '原生桥待探测'),
                                tone: _clipboard.realtimeSupported
                                    ? (_clipboard.realtimeBridgeAvailable.value
                                          ? Tone.success
                                          : Tone.neutral)
                                    : Tone.neutral,
                                dense: true,
                              ),
                            ],
                          ),
                          SizedBox(height: m.kSpace2),
                          Obx(() {
                            final notice = _clipboard.realtimeNotice.value;
                            return Text(
                              notice ??
                                  '默认关闭。开启后应用运行期间监听系统剪切板并加密同步到当前节点，'
                                      '远端条目写入桌面系统剪切板（Cmd+V / Ctrl+V 直接粘贴）；'
                                      '密码管理器/敏感标记内容不采集。',
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize12,
                                color: notice != null
                                    ? s.warning.color
                                    : s.textTertiary,
                                height: 1.6,
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    AppSwitch(
                      value: _clipboard.realtimeEnabled.value,
                      onChanged: _toggleRealtimeClipboard,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
