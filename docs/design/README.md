# Design System 文档索引

本目录按主题拆分设计系统资料。**根目录 `DESIGN.md` 是当前设计规则和机器可读令牌的唯一权威来源**；本目录的专项文档负责展开具体主题或保存历史记录。

| 文档 | 内容 | 何时阅读 |
|---|---|---|
| [../../DESIGN.md](../../DESIGN.md) | 当前视觉原则、材质、平台适配、编写与验收规则 | 所有 UI 任务 |
| [foundations.md](foundations.md) | 色彩、尺寸、文字与主题分层 | 设计基础与令牌相关任务 |
| [motion.md](motion.md) | 动效规则与场景参数 | 修改动效时 |
| [components.md](components.md) | 共享组件与组件分工 | 新增或调整组件时 |
| [labs.md](labs.md) | 实验室设计边界与经验 | 修改 UI 实验室时 |
| [migration-status.md](migration-status.md) | 历史迁移快照、待核验缺口 | 规划清理工作时 |
| [decisions/design-evolution.md](decisions/design-evolution.md) | v1 / v2 / Native 演进 | 需要历史背景时 |
| [decisions/open-decisions.md](decisions/open-decisions.md) | 历史冲突与待复核决策 | 修改相关设计决策前 |
| [decisions/history.md](decisions/history.md) | 相关提交摘要 | 追溯历史时 |

## 维护约定

- 当前令牌只维护在根目录 `DESIGN.md` 的 YAML frontmatter 中，不复制到第二份 `tokens.yaml`。
- 当前规范只维护在根目录 `DESIGN.md`；专项文档不得重新定义同一条基础规则。
- 迁移状态必须注明最近核验日期；旧快照未经核验不得标为当前状态。
- 新决策应记录结论、理由、影响范围和生效日期；被替代的方案标记为历史，不与现行规范并列。
- 实验室操作细节以 `docs/ui_labs.md` 为准，本目录的 `labs.md` 只保存设计系统视角的边界与经验。
