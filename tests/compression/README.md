# 自适应压缩测试与校准基础设施

本目录只服务 [PRD §5 / §6.1–6.2](../../docs/PRD/2026-12-15-自适应压缩-prd.md) 的测试、校准与验收准备，**不包含业务代码**，也不修改 Rust/Flutter 实现。

## 能做什么

| 能力 | 入口 | 适用范围 |
|---|---|---|
| 合成媒体 fixture（AVI / MPEG-TS / 损坏 / 无音轨 / 多音轨 / 封面 / HDR / VFR / 旋转等） | `run.sh fixtures` | 云端与本机 |
| 合成素材自动化验收（环境、判定、隔离、校准、语义、模板） | `run.sh accept` | 云端与本机 |
| 四预设同副本矩阵（HDR/10-bit、多声道、多格式、音画时长、SSIM/VMAF） | `run.sh accept` 的 `I 预设矩阵` | 云端与本机 |
| 只读来源 → 隔离代表样本副本（含大文件截取、覆盖桶、来源快照） | `run.sh prepare-copy` | 本机（需要真实样本） |
| 候选压缩参数矩阵校准与报告 | `run.sh calibrate` | 云端（fixture）/ 本机（真实副本） |
| 五种源文件策略独立副本 + 真实样本清单 | `run.sh real-matrix` | 本机 |
| 校准报告模板 / §5.4 证据回填模板 / 真实样本清单 | `templates/` | 人工填写 |

## 目录

```
tests/compression/
├── run.sh                  # 统一入口
├── config/
│   ├── fixtures.json       # fixture 清单与 ffprobe 预期
│   ├── sample-selection.json # 真实样本扩展名、预算、覆盖桶、五种策略
│   └── preset-candidates.json # PRD 4.4 候选参数矩阵（非生产配置）
├── fixtures/               # 生成器与默认输出目录（生成媒体已忽略）
│   └── generated/          # 不提交 Git
├── lib/
│   ├── common.py           # 路径安全、命令、哈希、模板渲染
│   ├── probe.py            # ffprobe 归一化与 PRD 4.3 判定
│   ├── fixtures.py         # 合成 fixture 生成
│   ├── isolation.py        # 代表样本选择、复制、截取、策略副本
│   ├── calibration.py      # FFmpeg 参数矩阵、SSIM/PSNR/VMAF、报告
│   ├── policy.py           # 5%/删除策略/有效总数的测试侧契约
│   ├── acceptance.py       # 合成素材验收
│   ├── real_matrix.py      # 本机真实样本清单与复核
│   └── cli.py              # 命令行解析
└── templates/
    ├── calibration-report.md
    ├── acceptance-evidence.md   # PRD §5.4 回填模板
    └── real-sample-checklist.md
```

## 环境变量

| 变量 | 用途 |
|---|---|
| `SLIME_MEDIA_SAMPLE_ROOT` | 真实样本来源目录，**只读**；脚本不写入、不改名、不转码 |
| `SLIME_MEDIA_TEST_ROOT` | 隔离测试目录；base 副本、策略副本、清单与日志都写在这里 |
| `SLIME_COMPRESSION_FIXTURES` | 可选，合成 fixture 输出目录；默认 `fixtures/generated/` |

真实样本目录和测试目录必须互相独立，且不能是文件系统根、用户主目录或仓库根。测试目录不能位于来源目录内，来源目录也不能位于测试目录内。

## 快速开始（云端 / 无真实样本）

```bash
# 1. 生成合成 fixture（core + extended；optional 需要额外显式选择）
bash tests/compression/run.sh fixtures --groups core,extended

# 2. 跑自动化验收：环境、fixture 判定、隔离、校准管线、四预设矩阵、5% 语义、模板
bash tests/compression/run.sh accept

# 3. Rust 侧 #62 定向自动化：严格 5% 真实转码、故障注入崩溃恢复、去重、故障矩阵
bash scripts/compression_check.sh --acceptance
```

验收只输出结论表，完整日志和摘要位于：

```
${TMPDIR:-/tmp}/slime_compression/accept/<时间戳>/
  ├── acceptance-summary.md
  ├── acceptance-summary.json
  ├── calibration/calibration-report.md
  └── ...
```

> 合成素材验收只证明“测试基础设施可用”，**不能**作为 PRD §5.4 的真实样本/真机证据。
> 云端 FFmpeg 若没有 `libvmaf`，报告会明确写 `—`，不会用 SSIM 冒充 VMAF。

## 本机真实样本流程

```bash
export SLIME_MEDIA_SAMPLE_ROOT=/path/to/sample-root      # 只读
export SLIME_MEDIA_TEST_ROOT=/path/to/isolated-test-root # 可写、独立

# 1. 先 dry-run 看覆盖与预算，不写测试目录
bash tests/compression/run.sh prepare-copy --dry-run

# 2. 复制代表样本；大文件超过阈值时在测试目录截取 30–90 秒
bash tests/compression/run.sh prepare-copy

# 3. 为五种源文件策略生成独立副本，并生成真实样本清单
bash tests/compression/run.sh real-matrix --test-root "$SLIME_MEDIA_TEST_ROOT" --stage

# 4. 可选：在真实副本上跑全量候选参数矩阵
bash tests/compression/run.sh real-matrix --test-root "$SLIME_MEDIA_TEST_ROOT" --no-stage --calibrate
```

产物：

- `manifests/<时间戳>-base.json`：来源快照、选中样本、ffprobe 基线、覆盖桶、截取记录。
- `strategies/<keep|delete|confirm|over5|trash>/`：五种策略的独立工作副本与清单。
- `real-matrix-checklist.md`：样本表、覆盖表、策略表、人工验收矩阵。
- `real-matrix-summary.json`：来源/base/策略副本复核结果。

## 安全边界

- 所有写操作只发生在测试目录或 `TMPDIR`；来源目录只读。
- `prepare-copy` 在复制前后比较来源目录的文件数量、总体积和路径/mtime 摘要；变化即中止。
- 策略副本从 base 副本复制，删除测试不会污染 base；base 只用于复核和再次派生。
- 不硬编码真实个人目录、外置卷、节点域名或凭据；清单与媒体不提交 Git。
- FFmpeg 命令使用参数数组直接启动，不经过 shell。

## 校准与证据

- 候选参数在 `config/preset-candidates.json`，只是 PRD 4.4 的测试基线，不是生产配置。
- 最终 CRF/preset/音频码率/尺寸与码率档位必须由真实样本校准后写入代码集中配置，并提升规则版本。
- 质量结论必须结合 VMAF/SSIM、码率、体积、速度与人工 HDR/音画同步/字幕检查。
- 回填 PRD §5.4 时使用 [templates/acceptance-evidence.md](templates/acceptance-evidence.md)，不要编造“已验收”。

## 已知限制

- 合成 fixture 使用 `testsrc2`/`sine`，不能代表真实画质分布，只验证流程与边界。
- 尺寸/码率组合默认不跑；需要 `calibrate --ladders` 或 `real-matrix --calibrate`，任务数会成倍增加。
- 云端 FFmpeg 可能没有 `libvmaf`；报告会记录能力缺失并保留 `—`，不以 SSIM 冒充。
- 四预设矩阵只证明合成样本上的参数/容器/声道/10-bit/音画时长与指标管线；HDR 主观色彩、音画同步听感与真实样本 VMAF 仍需人工复核。
- Windows/macOS/iOS 的真机行为无法由本目录脚本替代，仍需按 PRD 5.2.14 人工验收。
- 故障注入钩子只在调试/测试构建启用（`debug_assertions`），发布构建为空操作；`cargo test -p compression_module` 与 `scripts/compression_check.sh --acceptance` 均会覆盖。
