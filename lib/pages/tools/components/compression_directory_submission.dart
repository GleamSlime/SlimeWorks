import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression_service.dart';

/// 单个目录草稿的添加/重试结果；错误按目录隔离，避免中断其他草稿。
class CompressionDirectorySubmitOutcome {
  const CompressionDirectorySubmitOutcome({
    required this.retried,
    required this.added,
    required this.failures,
  });

  final int retried;
  final int added;
  final List<String> failures;
}

/// 普通添加与“调整设置后重试”共用同一服务契约。
///
/// 重复路径返回 `created:false` 时不能静默成功：活动目录先拒绝，
/// 已结束目录则更新配置并调用同一个目录重试入口。
Future<CompressionDirectorySubmitOutcome> submitCompressionDirectories({
  required CompressionService service,
  required List<CompressionDirectoryConfig> configs,
  required String? retryDirectoryId,
}) async {
  final failures = <String>[];
  var retried = 0;
  var added = 0;
  for (final config in configs) {
    final path = config.path;
    try {
      if (retryDirectoryId != null && configs.length == 1) {
        await service.updateDirectory(retryDirectoryId, config);
        retried += await service.retryDirectory(retryDirectoryId);
      } else {
        final result = await service.addDirectory(config);
        if (result.created) {
          added++;
        } else {
          final latest = await service.fetchStatus();
          final matches = latest.directories.where(
            (dir) => dir.id == result.directory.id,
          );
          final existing = matches.isNotEmpty
              ? matches.first
              : result.directory;
          if (existing.cancellable > 0 || existing.isScanning) {
            throw const CompressionException(
              '该目录正在扫描或压缩；请先取消或等待当前任务结束，再调整设置重试。',
            );
          }
          await service.updateDirectory(result.directory.id, config);
          retried += await service.retryDirectory(result.directory.id);
        }
      }
    } on CompressionException catch (error) {
      failures.add('$path：${error.message}');
    } catch (error) {
      failures.add('$path：${CompressionException.from(error).message}');
    }
  }
  return CompressionDirectorySubmitOutcome(
    retried: retried,
    added: added,
    failures: failures,
  );
}
