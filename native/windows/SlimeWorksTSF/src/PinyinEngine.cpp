// SlimeWorks 拼音引擎实现（仅依赖 C++ 标准库；见 PinyinEngine.h 的设计约定）
#include "PinyinEngine.h"

#include <algorithm>
#include <cmath>
#include <utility>

namespace slimeworks::ime {
namespace {

// 内置最小词典：syllables 用单引号分隔音节，全拼=去掉单引号，简拼=各音节首字母。
// 词条数量刻意保持精简，仅覆盖首次引导与离线兜底（PRD Q6=A）；完整词库与
// 个人词频由节点维护，接入 librime 后本表会被替换。
struct RawEntry {
    const wchar_t* syllables;
    const wchar_t* word;
    int weight;
};

const RawEntry kDictionary[] = {
    // —— 演示/验收词条 ——
    {L"ni'hao", L"你好", 1000},
    {L"ni'hao", L"泥壕", 260},  // SlimeWorks 自定义词：与“你好”同音同简拼，供词频覆盖演示
    {L"ni'hao'ma", L"你好吗", 450},
    {L"shi'lai'mu", L"史莱姆", 1000},
    {L"shi'lai'mu'gong'fang", L"史莱姆工坊", 600},
    // —— 常用词 ——
    {L"ni'men", L"你们", 800},
    {L"ni'de", L"你的", 650},
    {L"wo'men", L"我们", 900},
    {L"wo'de", L"我的", 650},
    {L"wo'shi", L"我是", 500},
    {L"shi'jian", L"时间", 650},
    {L"shi'jie", L"世界", 500},
    {L"shi'qing", L"事情", 450},
    {L"shi'hou", L"时候", 450},
    {L"shu'ru'fa", L"输入法", 650},
    {L"shu'ru", L"输入", 550},
    {L"zhong'wen", L"中文", 650},
    {L"zhong'guo", L"中国", 700},
    {L"jian'qie'ban", L"剪切板", 550},
    {L"jian'tie'ban", L"剪贴板", 300},
    {L"xie'xie", L"谢谢", 650},
    {L"xie'xie'ni", L"谢谢你", 450},
    {L"jin'tian", L"今天", 600},
    {L"ming'tian", L"明天", 500},
    {L"zuo'tian", L"昨天", 400},
    {L"tian'qi", L"天气", 450},
    {L"hen'hao", L"很好", 600},
    {L"hao'de", L"好的", 650},
    {L"ke'yi", L"可以", 600},
    {L"ke'neng", L"可能", 450},
    {L"shen'me", L"什么", 650},
    {L"zen'me", L"怎么", 550},
    {L"wei'shen'me", L"为什么", 500},
    {L"zhe'ge", L"这个", 600},
    {L"na'ge", L"那个", 450},
    {L"xi'huan", L"喜欢", 500},
    {L"ce'shi", L"测试", 450},
    {L"wen'jian", L"文件", 500},
    {L"wen'ben", L"文本", 400},
    {L"tu'pian", L"图片", 500},
    {L"zhu'ti", L"主题", 400},
    {L"pi'fu", L"皮肤", 400},
    {L"she'zhi", L"设置", 500},
    {L"tong'bu", L"同步", 400},
    {L"jie'dian", L"节点", 450},
    {L"lian'xiang", L"联想", 400},
    {L"jian'pan", L"键盘", 450},
    {L"yi'ge", L"一个", 600},
    {L"mei'you", L"没有", 600},
    {L"zhi'dao", L"知道", 450},
    {L"xian'zai", L"现在", 500},
    {L"yin'wei", L"因为", 400},
    {L"suo'yi", L"所以", 400},
    {L"ha'ha", L"哈哈", 500},
    {L"qing'shao'deng", L"请稍等", 300},
    {L"zui'hou", L"最后", 300},
    {L"ru'guo", L"如果", 300},
    {L"dan'shi", L"但是", 300},
    {L"yi'jing", L"已经", 300},
    {L"hai'shi", L"还是", 300},
    {L"zhe'li", L"这里", 300},
    {L"na'li", L"那里", 250},
    {L"hao'ma", L"好吗", 350},
    {L"zai'jian", L"再见", 400},
    {L"zao'shang'hao", L"早上好", 350},
    {L"wan'shang'hao", L"晚上好", 350},
    {L"dui'bu'qi", L"对不起", 350},
    {L"mei'guan'xi", L"没关系", 300},
    // —— 单字（提高首字母/前缀输入的可用性） ——
    {L"ni", L"你", 900},
    {L"ni", L"泥", 120},
    {L"ne", L"呢", 300},
    {L"hao", L"好", 950},
    {L"hao", L"号", 200},
    {L"shi", L"是", 900},
    {L"shi", L"史", 260},
    {L"shi", L"事", 150},
    {L"lai", L"来", 500},
    {L"lai", L"莱", 200},
    {L"mu", L"姆", 180},
    {L"mu", L"母", 100},
    {L"mu", L"木", 80},
    {L"wo", L"我", 900},
    {L"men", L"们", 200},
    {L"de", L"的", 900},
    {L"le", L"了", 800},
    {L"zai", L"在", 800},
    {L"you", L"有", 800},
    {L"he", L"和", 500},
    {L"bu", L"不", 800},
    {L"ba", L"吧", 500},
    {L"ma", L"吗", 600},
    {L"a", L"啊", 300},
    {L"zhong", L"中", 600},
    {L"guo", L"国", 600},
    {L"ren", L"人", 500},
    {L"da", L"大", 500},
    {L"xiao", L"小", 450},
    {L"tian", L"天", 400},
    {L"jia", L"家", 350},
    {L"gong", L"工", 300},
    {L"fang", L"坊", 80},
    {L"mao", L"猫", 300},
    {L"hei", L"黑", 250},
    {L"fen", L"粉", 120},
    {L"hui", L"灰", 100},
    {L"qing", L"请", 300},
    {L"xie", L"谢", 250},
    {L"jin", L"今", 150},
    {L"ming", L"明", 150},
    {L"zuo", L"昨", 80},
    {L"qi", L"气", 100},
    {L"hen", L"很", 300},
    {L"ke", L"可", 200},
    {L"yi", L"以", 100},
    {L"shen", L"什", 100},
    {L"me", L"么", 100},
    {L"zen", L"怎", 60},
    {L"zhe", L"这", 250},
    {L"na", L"那", 200},
    {L"ge", L"个", 150},
    {L"xi", L"喜", 120},
    {L"huan", L"欢", 120},
    {L"ce", L"测", 100},
    {L"wen", L"文", 150},
    {L"jian", L"件", 120},
    {L"ben", L"本", 100},
    {L"tu", L"图", 120},
    {L"pian", L"片", 100},
    {L"ti", L"题", 80},
    {L"pi", L"皮", 60},
    {L"fu", L"肤", 60},
    {L"she", L"设", 80},
    {L"zhi", L"置", 80},
    {L"tong", L"同", 150},
    {L"jie", L"节", 100},
    {L"dian", L"点", 100},
    {L"lian", L"联", 80},
    {L"xiang", L"想", 100},
    {L"pan", L"盘", 100},
    {L"yi", L"一", 300},
    {L"mei", L"没", 250},
    {L"dao", L"道", 120},
    {L"xian", L"现", 150},
    {L"hou", L"候", 120},
    {L"yin", L"因", 60},
    {L"wei", L"为", 100},
    {L"suo", L"所", 60},
    {L"ha", L"哈", 150},
    {L"en", L"嗯", 150},
    {L"wei", L"喂", 100},
};

struct DictEntry {
    std::wstring full;      // 完整全拼（小写，无分隔）
    std::wstring initials;  // 声母简拼（各音节首字母）
    std::wstring word;
    int weight = 0;
};

struct DictIndex {
    std::vector<DictEntry> entries;
    std::unordered_map<wchar_t, std::vector<size_t>> byFirstLetter;
};

DictIndex BuildDictionaryIndex() {
    DictIndex index;
    const size_t count = sizeof(kDictionary) / sizeof(kDictionary[0]);
    index.entries.reserve(count);
    for (size_t i = 0; i < count; ++i) {
        const RawEntry& raw = kDictionary[i];
        DictEntry e;
        e.word = raw.word;
        e.weight = raw.weight;
        bool atSyllableStart = true;
        for (const wchar_t* p = raw.syllables; *p != L'\0'; ++p) {
            if (*p == L'\'') {
                atSyllableStart = true;
                continue;
            }
            e.full.push_back(*p);
            if (atSyllableStart && !e.full.empty()) {
                e.initials.push_back(*p);
                atSyllableStart = false;
            }
        }
        index.entries.push_back(std::move(e));
    }
    for (size_t i = 0; i < index.entries.size(); ++i) {
        const std::wstring& full = index.entries[i].full;
        if (!full.empty()) {
            index.byFirstLetter[full[0]].push_back(i);
        }
    }
    return index;
}

const DictIndex& GetDictionary() {
    static const DictIndex index = BuildDictionaryIndex();
    return index;
}

// 占位排序权重（与 PinyinEngine.h 注释一致）。
constexpr double kExactFullBonus = 2000.0;
constexpr double kPrefixFullBonus = 600.0;
constexpr double kExactInitialsBonus = 900.0;
constexpr double kPrefixInitialsBonus = 400.0;
constexpr double kSegmentBaseBonus = 300.0;
constexpr double kUserFreqAlpha = 650.0;

constexpr size_t kBeamPerPosition = 16;  // 切分 DP 每个输入位置保留的状态上限
constexpr int kMaxSegments = 6;          // 切分组合最多词数
constexpr size_t kMaxCombinedChars = 24; // 切分组合结果的最大字符数
constexpr uint32_t kMaxFreqCount = 1000000;

struct ScoredCandidate {
    Candidate cand;
    double baseScore = 0.0;
    size_t order = 0;
};

}  // namespace

PinyinEngine::PinyinEngine() {
    // 预热静态词典，避免首次按键时构造。
    (void)GetDictionary();
}

void PinyinEngine::Reset() {
    m_preedit.clear();
    m_candidates.clear();
}

bool PinyinEngine::AppendLetter(wchar_t ch) {
    if (ch >= L'A' && ch <= L'Z') {
        ch = static_cast<wchar_t>(ch - L'A' + L'a');
    }
    if (ch < L'a' || ch > L'z') {
        return false;
    }
    if (m_preedit.size() >= kMaxInputLength) {
        return false;
    }
    m_preedit.push_back(ch);
    RebuildCandidates();
    return true;
}

bool PinyinEngine::Backspace() {
    if (m_preedit.empty()) {
        return false;
    }
    m_preedit.pop_back();
    if (m_preedit.empty()) {
        m_candidates.clear();
        return false;
    }
    RebuildCandidates();
    return true;
}

void PinyinEngine::RecordSelection(const std::wstring& text) {
    if (text.empty()) {
        return;
    }
    uint32_t& count = m_userFreq[text];
    if (count < kMaxFreqCount) {
        ++count;
    }
}

void PinyinEngine::SeedUserFrequency(const std::wstring& text, uint32_t count) {
    if (text.empty()) {
        return;
    }
    m_userFreq[text] = count > kMaxFreqCount ? kMaxFreqCount : count;
}

uint32_t PinyinEngine::UserFrequency(const std::wstring& text) const {
    const auto it = m_userFreq.find(text);
    return it == m_userFreq.end() ? 0u : it->second;
}

void PinyinEngine::RebuildCandidates() {
    m_candidates.clear();
    const std::wstring& input = m_preedit;
    if (input.empty()) {
        return;
    }
    const DictIndex& dict = GetDictionary();
    const size_t inputLen = input.size();

    std::vector<ScoredCandidate> scored;
    scored.reserve(64);
    std::unordered_map<std::wstring, size_t> seen;  // 文本 -> scored 下标（去重保留最高基础分）

    auto add = [&](const std::wstring& text, const std::wstring& comment, double baseScore, size_t order) {
        if (text.empty()) {
            return;
        }
        const auto it = seen.find(text);
        if (it != seen.end()) {
            ScoredCandidate& existing = scored[it->second];
            if (baseScore > existing.baseScore) {
                existing.baseScore = baseScore;
                existing.cand.comment = comment;
                existing.order = order;
            }
            return;
        }
        ScoredCandidate sc;
        sc.cand.text = text;
        sc.cand.comment = comment;
        sc.baseScore = baseScore;
        sc.order = order;
        seen.emplace(text, scored.size());
        scored.push_back(std::move(sc));
    };

    // 1) 整词：全拼精确 / 全拼前缀 / 声母精确 / 声母前缀。
    for (size_t i = 0; i < dict.entries.size(); ++i) {
        const DictEntry& e = dict.entries[i];
        const size_t fullLen = e.full.size();
        const size_t initLen = e.initials.size();
        const double weight = static_cast<double>(e.weight);
        if (input == e.full) {
            add(e.word, L"", weight + kExactFullBonus, i);
        } else if (inputLen < fullLen && e.full.compare(0, inputLen, input) == 0) {
            const double ratio = static_cast<double>(inputLen) / static_cast<double>(fullLen);
            add(e.word, L"前缀", weight * 0.6 * ratio + kPrefixFullBonus, i);
        }
        if (input == e.initials && input != e.full) {
            add(e.word, L"简拼", weight * 0.8 + kExactInitialsBonus, i);
        } else if (inputLen >= 2 && inputLen < initLen && e.initials.compare(0, inputLen, input) == 0 &&
                   input != e.full) {
            add(e.word, L"简拼", weight * 0.35 + kPrefixInitialsBonus, i);
        }
    }

    // 2) 多词切分组合：把输入切成若干个完整全拼词（例如 nihaoshilaimu → 你好史莱姆）。
    struct SegState {
        std::wstring text;
        double weightSum = 0.0;
        int segments = 0;
    };
    std::vector<std::vector<SegState>> dp(inputLen + 1);
    dp[0].push_back(SegState{});
    for (size_t pos = 0; pos < inputLen; ++pos) {
        if (dp[pos].empty()) {
            continue;
        }
        const auto bucket = dict.byFirstLetter.find(input[pos]);
        if (bucket == dict.byFirstLetter.end()) {
            continue;
        }
        // dp[pos] 在遍历中可能被追加（当 pos 相同？不会：每次至少前进 1 个字符），
        // 先复制状态数，避免引用失效。
        const size_t stateCount = dp[pos].size();
        for (size_t si = 0; si < stateCount; ++si) {
            const SegState state = dp[pos][si];
            if (state.segments >= kMaxSegments) {
                continue;
            }
            for (const size_t di : bucket->second) {
                const DictEntry& e = dict.entries[di];
                const size_t len = e.full.size();
                if (pos + len > inputLen || input.compare(pos, len, e.full) != 0) {
                    continue;
                }
                SegState next;
                next.text = state.text + e.word;
                next.weightSum = state.weightSum + static_cast<double>(e.weight);
                next.segments = state.segments + 1;
                if (next.text.size() > kMaxCombinedChars) {
                    continue;
                }
                if (pos + len == inputLen) {
                    if (next.segments >= 2) {
                        const double avg = next.weightSum / static_cast<double>(next.segments);
                        add(next.text, L"分词", kSegmentBaseBonus + 0.5 * avg, dict.entries.size() + 1);
                    }
                } else if (dp[pos + len].size() < kBeamPerPosition) {
                    dp[pos + len].push_back(std::move(next));
                }
            }
        }
    }

    // 3) 叠加个人词频、排序并截断。
    for (ScoredCandidate& sc : scored) {
        const auto freqIt = m_userFreq.find(sc.cand.text);
        const uint32_t freq = freqIt == m_userFreq.end() ? 0u : freqIt->second;
        sc.cand.badge = freq;
        sc.cand.score = sc.baseScore + (freq > 0 ? kUserFreqAlpha * std::log1p(static_cast<double>(freq)) : 0.0);
    }
    std::stable_sort(scored.begin(), scored.end(), [](const ScoredCandidate& a, const ScoredCandidate& b) {
        if (a.cand.score != b.cand.score) {
            return a.cand.score > b.cand.score;
        }
        return a.order < b.order;
    });
    if (scored.size() > kMaxCandidates) {
        scored.resize(kMaxCandidates);
    }
    m_candidates.reserve(scored.size());
    for (ScoredCandidate& sc : scored) {
        m_candidates.push_back(std::move(sc.cand));
    }
}

}  // namespace slimeworks::ime
