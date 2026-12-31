// SlimeWorks 拼音引擎（Windows TSF 壳内置的最小全拼引擎）
//
// 设计约定：
// - 仅依赖 C++ 标准库，不包含任何 Windows 头文件，便于单独做纯逻辑自测
//   （tests/engine_selftest.cpp）。
// - 这里是 P0 壳的“占位引擎”：内置最小词典与排序公式，保证首次可用；
//   正式版本必须由 librime(+librime-predict) 桥接与 Rust ime_module 的统一排序
//   替换/接管（本文件的排序分不参与节点模型，不要在两处各写一套权威排序）。
// - 所有文本按 wchar_t 处理：Windows 上为 UTF-16，其它平台（macOS 自测）为 UTF-32，
//   引擎只做码元比较与拼接，不假设单个汉字的宽度。
#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

namespace slimeworks::ime {

/// 单个候选词条（与 Rust ime_module 的候选模型字段保持语义一致，原生壳只用到子集）。
struct Candidate {
    std::wstring text;     // 上屏文本
    std::wstring comment;  // 附带说明，例如“分词”“前缀”
    double score = 0.0;    // 原生占位排序分；接入节点/统一排序后由 Rust 侧覆盖
    uint32_t badge = 0;    // 个人词频累计选择次数（对应候选的 ×N 徽标）
};

/// 候选引擎统一接口：后续可替换为 librime 桥接实现，TSF 壳只依赖本接口。
class ICandidateEngine {
public:
    virtual ~ICandidateEngine() = default;

    /// 引擎名称（仅用于日志，不含用户输入）。
    virtual const wchar_t* Name() const = 0;

    /// 结束当前组合：清空拼音串与候选。
    virtual void Reset() = 0;

    /// 是否处于组合态（拼音串非空）。
    virtual bool IsComposing() const = 0;

    /// 当前拼音串（小写字母）。
    virtual const std::wstring& Preedit() const = 0;

    /// 追加一个字母（仅接受 A-Z / a-z，内部转小写）；达到长度上限或非法字符返回 false。
    virtual bool AppendLetter(wchar_t ch) = 0;

    /// 删除拼音串末尾字符；返回删除后是否仍处于组合态。
    virtual bool Backspace() = 0;

    /// 当前全部候选（已按分数降序去重）。
    virtual const std::vector<Candidate>& Candidates() const = 0;

    /// 记录一次用户选词：用于个人词频覆盖（P0 仅在内存生效）。
    virtual void RecordSelection(const std::wstring& text) = 0;
};

/// 内置最小全拼引擎：支持全拼整词、全拼前缀、声母简拼与多词切分组合。
///
/// 排序分（占位公式，单位任意）：
///   全拼精确命中   : weight + 2000
///   全拼前缀命中   : weight * 0.6 * (已输入长度 / 全拼长度) + 600
///   声母精确命中   : weight * 0.8 + 900
///   声母前缀命中   : weight * 0.35 + 400
///   多词切分组合   : 300 + 0.5 * (各词 weight 均值)
///   个人词频加权   : + 650 * ln(1 + 选择次数)
/// 例：默认“nh”下 你好(1700) 排在 泥壕(1108) 前；泥壕被选择 3 次后
/// 1108 + 650*ln(4) ≈ 2009，超过 你好 排到首位（对应 PRD“iPhone 选 3 次泥壕，
/// 其它端 nh 排前”的降级占位行为；跨端同步仍由节点 ime_module 完成）。
class PinyinEngine final : public ICandidateEngine {
public:
    PinyinEngine();

    const wchar_t* Name() const override { return L"slimeworks-pinyin-placeholder"; }
    void Reset() override;
    bool IsComposing() const override { return !m_preedit.empty(); }
    const std::wstring& Preedit() const override { return m_preedit; }
    bool AppendLetter(wchar_t ch) override;
    bool Backspace() override;
    const std::vector<Candidate>& Candidates() const override { return m_candidates; }
    void RecordSelection(const std::wstring& text) override;

    /// 预置个人词频（供后续接入节点个人模型时注入；当前 TSF 壳未接线）。
    void SeedUserFrequency(const std::wstring& text, uint32_t count);

    /// 读取某词当前累计选择次数；未记录返回 0。
    uint32_t UserFrequency(const std::wstring& text) const;

    static constexpr size_t kMaxInputLength = 40;  // 拼音串最大长度
    static constexpr size_t kMaxCandidates = 80;   // 候选总数上限

private:
    void RebuildCandidates();

    std::wstring m_preedit;
    std::vector<Candidate> m_candidates;
    std::unordered_map<std::wstring, uint32_t> m_userFreq;
};

}  // namespace slimeworks::ime
