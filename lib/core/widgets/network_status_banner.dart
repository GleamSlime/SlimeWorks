import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/network_monitor.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:get_it/get_it.dart';

/// 根布局的弱网提示。只在系统明确无连接时常驻；恢复后显示短暂成功提示。
class NetworkStatusBanner extends StatefulWidget {
  const NetworkStatusBanner({super.key, required this.child});
  final Widget child;

  @override
  State<NetworkStatusBanner> createState() => _NetworkStatusBannerState();
}

class _NetworkStatusBannerState extends State<NetworkStatusBanner> {
  bool _recoveredVisible = false;
  Timer? _hideRecovered;
  int _lastRecoveryGeneration = 0;

  @override
  void initState() {
    super.initState();
    NetworkMonitor.shared.addListener(_onNetworkChanged);
    _lastRecoveryGeneration = NetworkMonitor.shared.recoveryGeneration;
  }

  void _onNetworkChanged() {
    if (!mounted) return;
    final monitor = NetworkMonitor.shared;
    if (monitor.recoveryGeneration != _lastRecoveryGeneration) {
      _lastRecoveryGeneration = monitor.recoveryGeneration;
      _recoveredVisible = true;
      _hideRecovered?.cancel();
      _hideRecovered = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _recoveredVisible = false);
      });
      // 节点复探由当前页面的 BasePage 统一触发；无页面监听时这里补一次。
      if (GetIt.instance.isRegistered<NodeSettingsService>()) {
        unawaited(
          GetIt.instance<NodeSettingsService>().recheckOfflineNodes(),
        );
      }
    }
    setState(() {});
  }

  @override
  void dispose() {
    _hideRecovered?.cancel();
    NetworkMonitor.shared.removeListener(_onNetworkChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final offline = NetworkMonitor.shared.isOffline;
    return Column(
      children: [
        AnimatedSize(
          duration: const Duration(milliseconds: 180),
          alignment: Alignment.topCenter,
          child: offline || _recoveredVisible
              ? Material(
                  color: offline
                      ? Theme.of(context).colorScheme.errorContainer
                      : Theme.of(context).colorScheme.primaryContainer,
                  child: SafeArea(
                    bottom: false,
                    child: SizedBox(
                      width: double.infinity,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 5,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(
                              offline
                                  ? Icons.cloud_off_rounded
                                  : Icons.cloud_done_rounded,
                              size: 15,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              offline
                                  ? '当前无网络，已保留页面数据，联网后自动重试'
                                  : '网络已恢复',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        Expanded(child: widget.child),
      ],
    );
  }
}
