import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/pages/collection/picture/components/video_playback_session.dart';

void main() {
  group('formatFileSize', () {
    // ── 字节 ─────────────────────────────────────────────────────────────

    test('0 字节显示为 0.00 B', () {
      expect(formatFileSize(BigInt.zero), '0.00 B');
    });

    test('1 字节显示为 1.00 B', () {
      expect(formatFileSize(BigInt.one), '1.00 B');
    });

    test('1023 字节仍显示为 B', () {
      expect(formatFileSize(BigInt.from(1023)), '1023.00 B');
    });

    // ── KB 边界 ──────────────────────────────────────────────────────────

    test('1024 字节精确转换为 1.00 KB', () {
      expect(formatFileSize(BigInt.from(1024)), '1.00 KB');
    });

    test('1536 字节显示为 1.50 KB', () {
      expect(formatFileSize(BigInt.from(1536)), '1.50 KB');
    });

    test('1023 * 1024 + 1023 仍在 KB 范围内', () {
      final bytes = BigInt.from(1023 * 1024 + 1023);
      final result = formatFileSize(bytes);
      expect(result, endsWith('KB'));
    });

    // ── MB 边界 ──────────────────────────────────────────────────────────

    test('1 MB (1024^2) 精确转换为 1.00 MB', () {
      expect(formatFileSize(BigInt.from(1024 * 1024)), '1.00 MB');
    });

    test('10 MB 正确格式化', () {
      expect(formatFileSize(BigInt.from(10 * 1024 * 1024)), '10.00 MB');
    });

    test('1.5 MB 显示为 1.50 MB', () {
      expect(formatFileSize(BigInt.from((1.5 * 1024 * 1024).round())), '1.50 MB');
    });

    // ── GB 边界 ──────────────────────────────────────────────────────────

    test('1 GB 精确转换为 1.00 GB', () {
      expect(formatFileSize(BigInt.from(1024 * 1024 * 1024)), '1.00 GB');
    });

    test('2.5 GB 正确格式化', () {
      final bytes = BigInt.from((2.5 * 1024 * 1024 * 1024).round());
      expect(formatFileSize(bytes), '2.50 GB');
    });

    // ── TB 边界 ──────────────────────────────────────────────────────────

    test('1 TB 精确转换为 1.00 TB', () {
      expect(formatFileSize(BigInt.from(1024).pow(4)), '1.00 TB');
    });

    test('1.25 TB 正确格式化', () {
      final bytes = BigInt.from(1024).pow(4) * BigInt.from(5) ~/ BigInt.from(4);
      expect(formatFileSize(bytes), '1.25 TB');
    });

    // ── 超大值不超出 TB 范围（停在 TB 级别） ─────────────────────────────

    test('超过 1 PB 仍保留为 TB 计量（不使用 PB 标记）', () {
      // suffixes 只到 TB，超大值继续在 TB 范围内显示
      final bytes = BigInt.from(1024).pow(5); // 1 PB
      final result = formatFileSize(bytes);
      expect(result, endsWith('TB'));
    });

    // ── 精度验证 ──────────────────────────────────────────────────────────

    test('结果始终包含两位小数', () {
      for (final n in [0, 1, 100, 1024, 10000, 1048576]) {
        final result = formatFileSize(BigInt.from(n));
        // 格式必须为 "N.NN <unit>"
        expect(result, matches(r'^\d+\.\d{2} [A-Z]+$'), reason: 'n=$n 格式不正确: $result');
      }
    });
  });

  group('videoDownloadRateBytesPerSec', () {
    test('优先读取真实网络输入速率 raw-input-rate', () {
      expect(
        videoDownloadRateBytesPerSec({
          'raw-input-rate': 1536.0,
          'cache-speed': 99999.0,
        }),
        1536.0,
      );
    });

    test('兼容 cache-speed 与旧版 raw-bytes-per-sec 字段', () {
      expect(videoDownloadRateBytesPerSec({'cache-speed': 2048}), 2048.0);
      expect(
        videoDownloadRateBytesPerSec({'raw-bytes-per-sec': 4096}),
        4096.0,
      );
    });

    test('忽略负数、非数字和无穷值，避免角标显示异常', () {
      expect(videoDownloadRateBytesPerSec({'raw-input-rate': -1}), isNull);
      expect(videoDownloadRateBytesPerSec({'raw-input-rate': 'fast'}), isNull);
      expect(
        videoDownloadRateBytesPerSec({
          'raw-input-rate': double.infinity,
          'cache-speed': 100,
        }),
        100.0,
      );
    });
  });

  group('videoDownloadRateBytesPerSec', () {
    test('首个字段为 0 时继续使用后面的有效缓存速度', () {
      final rate = videoDownloadRateBytesPerSec({
        'raw-input-rate': 0,
        'cache-speed': 512 * 1024,
      });
      expect(rate, 512 * 1024);
    });

    test('所有字段都为 0 时仍返回 0', () {
      expect(
        videoDownloadRateBytesPerSec({
          'raw-input-rate': 0,
          'cache-speed': 0,
        }),
        0,
      );
    });
  });

  group('AvDownloadRateSampler', () {
    test('累计字节停止增长时不立刻把真实速度判为 0', () {
      final sampler = AvDownloadRateSampler();
      final t0 = DateTime(2026, 12, 7, 12, 0, 0);

      expect(sampler.sample(bytes: 1000, at: t0), isNull);
      expect(
        sampler.sample(
          bytes: 1000,
          at: t0.add(const Duration(milliseconds: 500)),
          observedBitrate: 16 * 1024 * 1024,
        ),
        2 * 1024 * 1024,
      );
    });

    test('有新增传输字节时优先使用真实差值', () {
      final sampler = AvDownloadRateSampler();
      final t0 = DateTime(2026, 12, 7, 12, 0, 0);

      sampler.sample(bytes: 1000, at: t0);
      final rate = sampler.sample(
        bytes: 3072,
        at: t0.add(const Duration(seconds: 1)),
        observedBitrate: 99 * 1024 * 1024,
      );
      expect(rate, closeTo(2072, 0.01));
    });

    test('字节回退或缺失时保留上一次有效速率，而不是归零', () {
      final sampler = AvDownloadRateSampler();
      final t0 = DateTime(2026, 12, 7, 12, 0, 0);

      sampler.sample(bytes: 1000, at: t0);
      final first = sampler.sample(
        bytes: 5120,
        at: t0.add(const Duration(seconds: 1)),
      );
      expect(first, 4120);

      expect(
        sampler.sample(
          bytes: -1,
          at: t0.add(const Duration(seconds: 2)),
        ),
        first,
      );
      expect(
        sampler.sample(
          bytes: 100,
          at: t0.add(const Duration(seconds: 3)),
        ),
        first,
      );
    });
  });

  group('formatVideoDownloadRate', () {
    test('零速率也显示明确文本，而不是隐藏角标', () {
      expect(formatVideoDownloadRate(0), '0 KB/s');
    });

    test('按 KB/s 与 MB/s 格式化', () {
      expect(formatVideoDownloadRate(1536), '2 KB/s');
      expect(formatVideoDownloadRate(1536 * 1024), '1.50 MB/s');
    });
  });
}
