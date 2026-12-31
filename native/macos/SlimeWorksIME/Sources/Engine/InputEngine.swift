import Foundation

/// 一次引擎调用（按键/选词/翻页/快照）之后的展示与上屏结果。
struct EngineOutput: Equatable {
    /// 引擎是否接受了这次按键（未接受时控制器可决定直通系统）。
    var handled: Bool = true
    /// 组合中的拼音串（显示在候选窗 preedit 区）。
    var preedit: String = ""
    /// 当前页候选文本。
    var candidates: [String] = []
    /// 当前页码（0 起）。
    var pageIndex: Int = 0
    /// 估算的总页数（至少为 1）。
    var pageCount: Int = 1
    /// 本次调用产生的上屏文本。
    var commit: String = ""

    var isComposing: Bool { !preedit.isEmpty || !candidates.isEmpty }
}

/// 输入引擎抽象：IMK 壳只依赖本协议；当前提供 librime 适配器与内置最小全拼表兜底。
protocol InputEngine: AnyObject {
    var displayName: String { get }
    var isReady: Bool { get }
    var lastError: String? { get }

    /// 读取当前上下文快照（不改变组合状态）。
    func contextSnapshot() -> EngineOutput
    /// 追加一个字母（小写 a-z）。
    func appendLetter(_ letter: Character) -> EngineOutput
    /// 空格：有候选时上屏首选，否则把空格交给引擎。
    func handleSpace() -> EngineOutput
    /// 退格：删除组合中的最后一个字母。
    func handleBackspace() -> EngineOutput
    /// 回车：提交原始输入（不选词）。
    func handleReturn() -> EngineOutput
    /// Esc：取消当前组合。
    func handleEscape() -> EngineOutput
    /// 选择当前页第 index 个候选（0 起）。
    func selectCandidateOnCurrentPage(_ index: Int) -> EngineOutput
    /// 翻页：backward=true 上一页，否则下一页。
    func changePage(backward: Bool) -> EngineOutput
    /// 清空当前组合（切换焦点/取消时调用）。
    func clearComposition()
}

/// 引擎初始化失败时抛出的可读错误。
enum RimeEngineError: LocalizedError {
    case initializationFailed(String)

    var errorDescription: String? {
        switch self {
        case .initializationFailed(let reason): return reason
        }
    }
}
