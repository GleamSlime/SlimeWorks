import Foundation

/// 上下文回调的接收盒（C 回调不能捕获上下文，经 userdata 指针传递）。
private final class RimeContextBox {
    var preedit: String = ""
    var cursorPos: Int = 0
    var pageNo: Int = 0
    var pageSize: Int = 0
    var isLastPage: Bool = true
    var highlightedIndex: Int = 0
    var candidates: [String] = []
    var commitPreview: String = ""
}

/// 上屏回调的接收盒。
private final class RimeCommitBox {
    var text: String = ""
}

/// C 上下文回调：把 RimeContext 拷贝进 Swift 对象，原指针只在回调期间有效。
private let swRimeContextCallback: SwRimeContextCallback = { userdata, preedit, cursorPos, pageNo, pageSize, isLastPage, highlightedIndex, candidates, candidateCount, commitPreview in
    guard let userdata = userdata else { return }
    let box = Unmanaged<RimeContextBox>.fromOpaque(userdata).takeUnretainedValue()
    box.preedit = preedit.map { String(cString: $0) } ?? ""
    box.cursorPos = Int(cursorPos)
    box.pageNo = Int(pageNo)
    box.pageSize = Int(pageSize)
    box.isLastPage = isLastPage
    box.highlightedIndex = Int(highlightedIndex)
    box.commitPreview = commitPreview.map { String(cString: $0) } ?? ""
    var list: [String] = []
    if let candidates = candidates {
        let count = Int(candidateCount)
        for i in 0..<max(0, count) {
            if let c = candidates[i] {
                list.append(String(cString: c))
            }
        }
    }
    box.candidates = list
}

/// C 上屏回调。
private let swRimeCommitCallback: SwRimeCommitCallback = { userdata, commitText in
    guard let userdata = userdata else { return }
    let box = Unmanaged<RimeCommitBox>.fromOpaque(userdata).takeUnretainedValue()
    box.text = commitText.map { String(cString: $0) } ?? ""
}

/// librime 适配器：经由 `rime_shim.c` 调用 rime_api.h 的
/// setup / initialize / start_maintenance / create_session / process_key /
/// get_context / get_commit / free_context / free_commit / destroy_session / finalize。
final class RimeEngine: InputEngine {
    let displayName = "librime"
    private var handle: OpaquePointer?
    private(set) var lastError: String?
    /// 组合过程中见过的最大页码，用于估算总页数（librime 只暴露 is_last_page）。
    private var maxPageSeen = 0

    var isReady: Bool { handle != nil }

    /// librime 版本（诊断用）。
    static var version: String {
        sw_rime_version().map { String(cString: $0) } ?? "unknown"
    }

    /// 创建引擎并完成首次部署；失败时抛出可读错误（不崩溃）。
    init(sharedDir: URL, userDir: URL, logDir: URL, schemaID: String) throws {
        var errBuf = [CChar](repeating: 0, count: 512)
        let created: OpaquePointer? = sharedDir.path.withCString { shared in
            userDir.path.withCString { user in
                logDir.path.withCString { log in
                    schemaID.withCString { schema in
                        sw_rime_create(shared, user, log, schema, &errBuf, errBuf.count)
                    }
                }
            }
        }
        guard let created = created else {
            let reason = String(cString: errBuf)
            let message = reason.isEmpty ? "librime 初始化失败" : reason
            lastError = message
            throw RimeEngineError.initializationFailed(message)
        }
        handle = created
    }

    deinit {
        if let handle = handle {
            sw_rime_destroy(handle)
        }
    }

    // MARK: - 内部采集

    private func fetchContext() -> EngineOutput {
        var out = EngineOutput()
        guard let handle = handle else { return out }
        let box = RimeContextBox()
        let ptr = Unmanaged.passUnretained(box).toOpaque()
        guard sw_rime_get_context(handle, swRimeContextCallback, ptr) else { return out }
        out.preedit = box.preedit
        out.candidates = box.candidates
        out.pageIndex = box.pageNo
        if box.preedit.isEmpty {
            maxPageSeen = 0
        } else {
            maxPageSeen = max(maxPageSeen, box.pageNo)
        }
        // is_last_page 为真时总页数 = maxPageSeen + 1；已翻回到更早页时也不会超过 maxPageSeen + 1；
        // 仅在当前处于最末已见页且 librime 仍提示后面还有页时 +1。
        let knownPages: Int
        if box.isLastPage || box.pageNo < maxPageSeen {
            knownPages = maxPageSeen + 1
        } else {
            knownPages = maxPageSeen + 2
        }
        out.pageCount = max(1, knownPages)
        return out
    }

    private func fetchCommit() -> String {
        guard let handle = handle else { return "" }
        let box = RimeCommitBox()
        let ptr = Unmanaged.passUnretained(box).toOpaque()
        guard sw_rime_get_commit(handle, swRimeCommitCallback, ptr) else { return "" }
        return box.text
    }

    /// 处理一个原始按键码并采集结果。
    func process(keycode: Int32, modifier: Int32 = 0) -> EngineOutput {
        guard let handle = handle else {
            return EngineOutput(handled: false)
        }
        let accepted = sw_rime_process_key(handle, keycode, modifier)
        var out = fetchContext()
        out.handled = accepted
        let commit = fetchCommit()
        if !commit.isEmpty { out.commit = commit }
        return out
    }

    // MARK: - InputEngine

    func contextSnapshot() -> EngineOutput {
        var out = fetchContext()
        out.handled = true
        return out
    }

    func appendLetter(_ letter: Character) -> EngineOutput {
        guard let ascii = letter.asciiValue else { return EngineOutput(handled: false) }
        // X11 keysym：小写字母即其 ASCII 码。
        return process(keycode: Int32(ascii))
    }

    func handleSpace() -> EngineOutput {
        let snapshot = fetchContext()
        if !snapshot.candidates.isEmpty {
            return selectCandidateOnCurrentPage(0)
        }
        return process(keycode: Int32(SW_RIME_KEY_SPACE))
    }

    func handleBackspace() -> EngineOutput {
        return process(keycode: Int32(SW_RIME_KEY_BACKSPACE))
    }

    func handleReturn() -> EngineOutput {
        let snapshot = fetchContext()
        guard let handle = handle, snapshot.isComposing else { return EngineOutput(handled: false) }
        // 回车提交原始输入（拼音字母，去掉 preedit 的音节分隔空格），而不是当前高亮候选。
        let raw = snapshot.preedit.replacingOccurrences(of: " ", with: "")
        sw_rime_clear_composition(handle)
        maxPageSeen = 0
        let commit = raw.isEmpty ? (snapshot.candidates.first ?? "") : raw
        return EngineOutput(handled: true, commit: commit)
    }

    func handleEscape() -> EngineOutput {
        clearComposition()
        var out = EngineOutput()
        out.handled = true
        return out
    }

    func selectCandidateOnCurrentPage(_ index: Int) -> EngineOutput {
        guard let handle = handle else { return EngineOutput(handled: false) }
        let ok = sw_rime_select_candidate_on_current_page(handle, Int32(index))
        var out = fetchContext()
        out.handled = ok || out.handled
        if !ok { out.handled = false }
        let commit = fetchCommit()
        if !commit.isEmpty { out.commit = commit }
        return out
    }

    func changePage(backward: Bool) -> EngineOutput {
        guard let handle = handle else { return EngineOutput(handled: false) }
        let ok = sw_rime_change_page(handle, backward)
        var out = fetchContext()
        out.handled = ok
        return out
    }

    func clearComposition() {
        guard let handle = handle else { return }
        sw_rime_clear_composition(handle)
        maxPageSeen = 0
    }
}
