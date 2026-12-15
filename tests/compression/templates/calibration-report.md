# 自适应压缩参数校准报告

> 本文件由 `tests/compression` 的候选参数矩阵生成，用于 PRD 4.4 调参与 5.4 证据回填。
> 生成结果不等于最终验收结论；真实画质、HDR、音画同步和主观观感必须由执行人复核。

## 0. 运行信息

| 项目 | 值 |
|---|---|
| 生成时间 | {{GENERATED_AT}} |
| 代码提交 | {{COMMIT}} |
| FFmpeg | {{FFMPEG_VERSION}} |
| 候选规则版本 | {{RULES_VERSION}} |
| 样本模式 | {{SAMPLE_MODE}} |
| 校准输入数 | {{INPUT_COUNT}} |
| VMAF 能力 | {{VMAF_STATUS}} |
| 产物目录 | {{ARTIFACT_DIR}} |

## 1. 结论摘要

{{SUMMARY_TABLE}}

判读口径：

- 节省率 = `(源体积 - 成品体积) / 源体积 × 100%`；`>= 0` 不代表有收益，成品不小于源文件时一律视为“无收益”。
- 速度 = 成品媒体时长 / 编码墙钟时间，仅用于横向比较，不代表产品 ETA 精度。
- VMAF 只有在 FFmpeg 编译了 `libvmaf` 时才有值；本机不可用时必须保留 `—`，不得用 SSIM 冒充 VMAF。
- 合成 fixture 的指标只证明管线可跑通，不能用于宣称“质量优先 VMAF ≥ 95”。真实结论需要第 5.1 节代表样本。

## 2. 逐任务结果

{{DETAIL_TABLE}}

## 3. 失败与跳过

{{FAILURE_TABLE}}

## 4. 备注与限制

{{NOTES}}

## 5. 人工检查（执行人必须逐项填写）

| 检查项 | 结论 | 证据/备注 |
|---|---|---|
| HDR 未错误转 SDR、颜色未发灰 | 待填写 | |
| 10-bit / 色彩信息保留 | 待填写 | |
| 音画同步 | 待填写 | |
| 多音轨数量与语言未被丢弃 | 待填写 | |
| 字幕/章节/封面保留策略 | 待填写 | |
| 旋转方向正确 | 待填写 | |
| VFR 未被强制改成错误帧率 | 待填写 | |
| 质量优先主观画质可接受 | 待填写 | |
| 文件小/速度优先的折中可接受 | 待填写 | |
| 保音质未对有损音频二次编码 | 待填写 | |

## 6. 参数定稿（校准完成后回填）

| 预设 | 视频编码/CRF/preset | 音频策略 | 尺寸/码率档位 | 规则版本 | 结论 |
|---|---|---|---|---|---|
| 质量优先 | 待填写 | 待填写 | 待填写 | 待填写 | 待填写 |
| 速度优先 | 待填写 | 待填写 | 待填写 | 待填写 | 待填写 |
| 文件小 | 待填写 | 待填写 | 待填写 | 待填写 | 待填写 |
| 保音质 | 待填写 | 待填写 | 待填写 | 待填写 | 待填写 |

## 7. 复现命令

```bash
# 1. 生成合成 fixture（媒体不提交 Git）
bash tests/compression/run.sh fixtures --groups core,extended

# 2. 合成素材管线冒烟（云端可执行）
bash tests/compression/run.sh accept

# 3. 本机真实样本：复制代表样本到隔离测试目录
SLIME_MEDIA_SAMPLE_ROOT=/path/to/sample-root \
SLIME_MEDIA_TEST_ROOT=/path/to/test-root \
bash tests/compression/run.sh prepare-copy

# 4. 本机真实样本：运行候选参数矩阵
bash tests/compression/run.sh calibrate \
  --manifest /path/to/test-root/manifests/<stamp>-base.json

# 5. 本机真实样本：生成五种策略工作副本与验收清单
bash tests/compression/run.sh real-matrix --test-root /path/to/test-root --stage
```

> 不要把真实个人目录、外置卷路径、样本清单或校准产物提交到 Git；证据截图与报告按 issue 或本地受控目录归档。
