# Agent 专项规范索引

根目录 `AGENTS.md` 是所有任务必须遵守的核心规则。本索引是专项文档加载条件的**唯一来源**；专项文档正文不重复声明加载条件。

| 任务场景 | 必须加载 | 说明 |
|---|---|---|
| 所有任务 | 根目录 `AGENTS.md` | 项目架构、安全底线、工作区保护和基本开发约定。 |
| 定位或理解模块 | `docs/README.md` | 先使用项目导航定位模块，不要盲目全仓搜索。 |
| 修改远程节点、Node Server、节点选择或本机/远程行为 | `node-architecture.md` | 涉及数据/业务功能时，即使改动入口看似普通页面，也要确认远程节点行为。 |
| 修改 Rust 异步链路、缓存、队列、生命周期、跨模块契约或重构 | `engineering.md` | 普通一次性请求和局部 UI loading 不需要机械套用复杂状态机。 |
| 修改 Windows 原生入口、托盘、更新或卸载 | `windows.md` | 仅 Windows 专项任务加载。 |
| 用户要求先写 PRD、PRD 确认后实施，或实质调整既有 PRD | `prd-workflow.md` | 普通 Bug 修复不因本规范自动要求新建 PRD。 |
| 修改节点高风险数据链路或用户要求全量模拟回归 | `testing.md` | 按文档列出的路径触发，不把所有节点改动都扩大为全量回归。 |
| 用户要求实现并交付代码，或明确要求提交/推送/跟踪 CI | `git-workflow.md` | 只读审查、解释和方案讨论不执行 Git 写操作。 |
| 使用 Dart/Flutter MCP、模拟器、真机或 UI Inspector | `tooling.md` | 仅涉及相应工具时加载。 |
| 执行 Flutter/Cargo/本地打包 | `docs/dev-environment.md` | 项目环境与 SDK 的唯一详细说明。 |
| 新增/修改/关闭 Issue | `docs/issues.md` | Issue 命名、Sub-issues、状态和关联规则的唯一来源。 |

## 加载原则

只读取当前任务确实涉及的规范，不要仅因索引中列出某份文档就加载它；任务范围变化后再补充加载对应文档。常见组合：普通 Flutter 页面以根 `AGENTS.md` + `docs/README.md` 为主，涉及远程数据补 `node-architecture.md`；Rust 业务或复杂链路补 `engineering.md`；交付提交补 `git-workflow.md`，命中 `testing.md` 路径时同时加载它。
