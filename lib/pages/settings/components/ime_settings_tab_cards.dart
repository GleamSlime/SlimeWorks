part of 'ime_settings_tab.dart';

extension _ImeSettingsTabCards on _ImeSettingsTabState {
  Widget _buildManifestCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('节点词库', icon: StrokeIcons.cloudDownload),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Obx(() {
            final status = _ime.nodeStatus.value;
            final manifest = _ime.manifest.value;
            final error = _ime.nodeError.value;
            final loading = _ime.loadingManifest.value;
            final (statusLabel, tone) = switch (status) {
              ImeNodeStatus.unknown => (loading ? '检查中…' : '未检查', Tone.neutral),
              ImeNodeStatus.supported =>
                manifest?.hasPackage == true
                    ? ('词库版本 ${manifest!.version}', Tone.success)
                    : ('节点尚未发布词库', Tone.warning),
              ImeNodeStatus.unsupported => ('节点版本不支持', Tone.danger),
              ImeNodeStatus.unauthorized => ('授权失败', Tone.danger),
              ImeNodeStatus.unreachable => ('节点不可达', Tone.danger),
            };
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: m.kSpace32,
                      height: m.kSpace32,
                      decoration: BoxDecoration(
                        color: s.accentContainer,
                        borderRadius: m.radius8,
                      ),
                      child: DrawIcon(
                        StrokeIcons.cloudDownload,
                        size: m.iconSize16,
                        color: s.accent,
                      ),
                    ),
                    SizedBox(width: m.kSpace10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '节点词库清单',
                            style: AppTextStyles.cardTitle(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          SizedBox(height: m.kSpace2),
                          Text(
                            '当前节点：${_ime.currentNodeLabel}',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.textTertiary,
                              height: 1.6,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    StatusChip(label: statusLabel, tone: tone, dense: true),
                  ],
                ),
                if (error != null) ...[
                  SizedBox(height: m.kSpace10),
                  _InfoBanner(
                    text: error,
                    tone: status == ImeNodeStatus.unsupported
                        ? Tone.danger
                        : Tone.warning,
                  ),
                ],
                if (status == ImeNodeStatus.supported && manifest != null) ...[
                  SizedBox(height: m.kSpace12),
                  _KeyValueLine(label: '档位', value: _ImeSettingsTabState._tierLabel(manifest.tier)),
                  _KeyValueLine(
                    label: '词库大小',
                    value: manifest.hasPackage
                        ? formatByteSize(manifest.sizeBytes)
                        : '—',
                  ),
                  _KeyValueLine(
                    label: '最低客户端版本',
                    value: manifest.minClientVersion.isEmpty
                        ? '—'
                        : manifest.minClientVersion,
                  ),
                  _KeyValueLine(
                    label: '支持方案',
                    value: manifest.schemas.isEmpty
                        ? '—'
                        : manifest.schemas.join('、'),
                  ),
                  _KeyValueLine(
                    label: 'SHA-256',
                    value: manifest.sha256.isEmpty
                        ? '—'
                        : _ImeSettingsTabState._shortHash(manifest.sha256),
                  ),
                  if (!manifest.hasPackage) ...[
                    SizedBox(height: m.kSpace8),
                    Text(
                      '节点尚未发布词库包（版本 0.0.0），发布后重新检查即可看到版本与校验信息。',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                        height: 1.6,
                      ),
                    ),
                  ],
                ],
                SizedBox(height: m.kSpace12),
                Obx(() {
                  final installed = _ime.installedDictionary.value;
                  final syncing = _ime.dictionarySyncing.value;
                  final dictError = _ime.dictionaryError.value;
                  final pkgReady = manifest?.hasPackage == true;
                  final progress = _ime.dictionaryProgress.value;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (installed != null) ...[
                        SizedBox(height: m.kSpace8),
                        _KeyValueLine(
                          label: '已安装词库',
                          value:
                              '${installed.version}（${installed.tier}）'
                              ' · ${_ImeSettingsTabState._shortHash(installed.sha256)}',
                        ),
                      ],
                      if (syncing) ...[
                        SizedBox(height: m.kSpace8),
                        Text(
                          '正在下载并校验词库：${(progress * 100).round()}%',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.textSecondary,
                          ),
                        ),
                      ],
                      if (dictError != null && !syncing) ...[
                        SizedBox(height: m.kSpace8),
                        Text(
                          dictError,
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.warning.color,
                            height: 1.6,
                          ),
                        ),
                      ],
                      SizedBox(height: m.kSpace12),
                      Wrap(
                        spacing: m.kSpace8,
                        runSpacing: m.kSpace8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          AnimatedButton(
                            label: '检查词库',
                            icon: StrokeIcons.sync,
                            variant: AnimatedButtonVariant.secondary,
                            loading: loading,
                            onTap: () => _refreshManifest(showMessage: true),
                          ),
                          AnimatedButton(
                            label: syncing ? '安装中…' : '下载并安装词库',
                            icon: StrokeIcons.cloudDownload,
                            variant: AnimatedButtonVariant.secondary,
                            loading: syncing,
                            onTap: pkgReady && !syncing
                                ? _syncDictionary
                                : null,
                          ),
                          if (installed != null)
                            AnimatedButton(
                              label: '回滚上一版本',
                              icon: StrokeIcons.restore,
                              variant: AnimatedButtonVariant.secondary,
                              loading: syncing,
                              onTap: !syncing ? _rollbackDictionary : null,
                            ),
                        ],
                      ),
                      SizedBox(height: m.kSpace8),
                      Text(
                        '下载对应档位词库包并校验 SHA-256 后原子切换版本，失败时保留现有词库；'
                        '安装成功后同步写入输入法共享配置。',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: s.textTertiary,
                          height: 1.6,
                        ),
                      ),
                    ],
                  );
                }),
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _buildRankingCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('排序参数', icon: StrokeIcons.tune),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Obx(() {
            final ready = _remoteReady;
            final ranking = _ranking;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '统一联想排序权重（由节点下发并保存，多端共用同一套公式）',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace8),
                if (_rankingError != null)
                  _InfoBanner(text: _rankingError!, tone: Tone.warning)
                else if (ranking != null)
                  Wrap(
                    spacing: m.kSpace16,
                    runSpacing: m.kSpace6,
                    children: [
                      _MetricText(
                        label: 'α 权重',
                        value: _ImeSettingsTabState._fmtDouble(ranking.alpha),
                      ),
                      _MetricText(
                        label: 'β 上下文',
                        value: _ImeSettingsTabState._fmtDouble(ranking.beta),
                      ),
                      _MetricText(
                        label: 'γ 近期',
                        value: _ImeSettingsTabState._fmtDouble(ranking.gamma),
                      ),
                      _MetricText(
                        label: '半衰期',
                        value: '${_ImeSettingsTabState._fmtDouble(ranking.halfLifeDays)} 天',
                      ),
                    ],
                  )
                else
                  Text(
                    '暂无排序参数',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      color: s.textTertiary,
                    ),
                  ),
                SizedBox(height: m.kSpace12),
                Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: [
                    AnimatedButton(
                      label: '编辑排序参数',
                      icon: StrokeIcons.tune,
                      variant: AnimatedButtonVariant.secondary,
                      loading: _savingRanking,
                      onTap: ready ? _openRankingDialog : null,
                    ),
                    AnimatedButton(
                      label: '恢复默认',
                      variant: AnimatedButtonVariant.secondary,
                      onTap: ready && !_savingRanking ? _resetRanking : null,
                    ),
                  ],
                ),
                if (!ready) ...[
                  SizedBox(height: m.kSpace8),
                  _InfoBanner(
                    text: '节点输入法能力不可用，排序参数暂不可编辑。',
                    tone: Tone.warning,
                  ),
                ],
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _buildUserModelCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('个人词频模型', icon: StrokeIcons.insights),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Obx(() {
            final ready = _remoteReady;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '节点是个人词频的唯一权威存储；这里查看、置顶、删除或清空当前节点的个人词条。',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace10),
                Wrap(
                  spacing: m.kSpace16,
                  runSpacing: m.kSpace6,
                  children: [
                    _MetricText(label: '个人词条', value: '${_stats.termCount}'),
                    _MetricText(label: '选词事件', value: '${_stats.eventCount}'),
                    _MetricText(label: '同步游标', value: '$_syncCursor'),
                  ],
                ),
                SizedBox(height: m.kSpace8),
                Text(
                  _lastSync == null
                      ? '尚未手动同步'
                      : '上次同步：${formatUnixTime(_lastSync!.syncedAt)}，'
                            '拉取 ${_lastSync!.pulledCount} 条'
                            '（${_lastSync!.pages} 页），'
                            '游标 ${_lastSync!.fromCursor} → ${_lastSync!.cursor}',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace12),
                Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: [
                    AnimatedButton(
                      label: '刷新词频',
                      icon: StrokeIcons.refresh,
                      variant: AnimatedButtonVariant.secondary,
                      loading: _loadingData,
                      onTap: ready ? _reloadStatsAndTerms : null,
                    ),
                    AnimatedButton(
                      label: '手动同步',
                      icon: StrokeIcons.sync,
                      variant: AnimatedButtonVariant.secondary,
                      loading: _syncingNow,
                      onTap: ready && !_syncingNow ? _manualSync : null,
                    ),
                    AnimatedButton(
                      label: '清空个人模型',
                      icon: StrokeIcons.deleteSweep,
                      variant: AnimatedButtonVariant.dangerTonal,
                      loading: _clearingModel,
                      onTap: ready && !_clearingModel ? _clearUserModel : null,
                    ),
                  ],
                ),
                if (_userModelError != null) ...[
                  SizedBox(height: m.kSpace10),
                  _InfoBanner(text: _userModelError!, tone: Tone.warning),
                ],
                if (!ready) ...[
                  SizedBox(height: m.kSpace10),
                  const _InfoBanner(
                    text: '节点输入法能力不可用，无法读取或修改个人词频。',
                    tone: Tone.warning,
                  ),
                ],
                SizedBox(height: m.kSpace12),
                Divider(
                  height: m.strokeHairline,
                  thickness: m.strokeHairline,
                  color: s.hairline,
                ),
                SizedBox(height: m.kSpace8),
                if (_terms.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: m.kSpace12),
                    child: Text(
                      ready ? '暂无个人词条' : '个人词条列表不可用',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                      ),
                    ),
                  )
                else
                  Column(
                    children: [
                      for (final term in _terms)
                        _buildTermRow(context, term, enabled: ready),
                    ],
                  ),
                if (_hasMoreTerms) ...[
                  SizedBox(height: m.kSpace8),
                  AnimatedButton(
                    label: '加载更多词条',
                    variant: AnimatedButtonVariant.secondary,
                    loading: _loadingMoreTerms,
                    onTap: ready ? _loadMoreTerms : null,
                  ),
                ],
              ],
            );
          }),
        ),
      ],
    );
  }

}
