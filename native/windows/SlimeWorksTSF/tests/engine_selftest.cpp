// SlimeWorks 拼音引擎与轻量 JSON 解析器的纯逻辑自测。
//
// 本文件不包含任何 Windows 头文件，可在 macOS / Linux 上用普通 C++17 编译器
// 构建并运行（仅验证纯逻辑，不代表 Windows TSF 壳已经编译或验收）：
//   c++ -std=c++17 -Wall -Wextra -I src tests/engine_selftest.cpp src/PinyinEngine.cpp src/MiniJson.cpp -o /tmp/sw_engine_selftest
#include "../src/MiniJson.h"
#include "../src/PinyinEngine.h"

#include <cstdio>
#include <string>
#include <vector>

namespace {

int g_failures = 0;

// 把 wchar_t 描述文本转成 UTF-8 再输出，兼容 macOS(UTF-32) 与 Windows(UTF-16) 的 wchar_t 宽度差异。
std::string WideToUtf8(const wchar_t* text) {
    std::string out;
    for (const wchar_t* p = text; p != nullptr && *p != L'\0'; ++p) {
        const unsigned long cp = static_cast<unsigned long>(*p);
        if (cp <= 0x7F) {
            out.push_back(static_cast<char>(cp));
        } else if (cp <= 0x7FF) {
            out.push_back(static_cast<char>(0xC0 | ((cp >> 6) & 0x1F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else if (cp <= 0xFFFF) {
            out.push_back(static_cast<char>(0xE0 | ((cp >> 12) & 0x0F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        } else {
            out.push_back(static_cast<char>(0xF0 | ((cp >> 18) & 0x07)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
            out.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
        }
    }
    return out;
}

void Expect(bool condition, const wchar_t* what) {
    const std::string utf8 = WideToUtf8(what);
    if (condition) {
        std::printf("  [通过] %s\n", utf8.c_str());
    } else {
        std::printf("  [失败] %s\n", utf8.c_str());
        ++g_failures;
    }
}

void TypeText(slimeworks::ime::PinyinEngine& engine, const std::wstring& letters) {
    engine.Reset();
    for (wchar_t ch : letters) {
        engine.AppendLetter(ch);
    }
}

bool HasCandidate(const std::vector<slimeworks::ime::Candidate>& list, const std::wstring& text, size_t* index = nullptr) {
    for (size_t i = 0; i < list.size(); ++i) {
        if (list[i].text == text) {
            if (index != nullptr) {
                *index = i;
            }
            return true;
        }
    }
    return false;
}

void TestEngine() {
    std::printf("[引擎] PinyinEngine\n");
    slimeworks::ime::PinyinEngine engine;

    // 1. nihao → 你好 排首位
    TypeText(engine, L"nihao");
    Expect(engine.Preedit() == L"nihao", L"输入 nihao 后 preedit 正确");
    Expect(!engine.Candidates().empty() && engine.Candidates()[0].text == L"你好", L"nihao 首候选为 你好");
    Expect(HasCandidate(engine.Candidates(), L"泥壕"), L"nihao 候选中同时存在同音的 泥壕");

    // 2. shilaimu → 史莱姆 排首位
    TypeText(engine, L"shilaimu");
    Expect(!engine.Candidates().empty() && engine.Candidates()[0].text == L"史莱姆", L"shilaimu 首候选为 史莱姆");

    // 3. nh → 你好 在 泥壕 之前
    TypeText(engine, L"nh");
    size_t nihaoIndex = 0;
    size_t nihaoLoudIndex = 0;
    const bool hasNihao = HasCandidate(engine.Candidates(), L"你好", &nihaoIndex);
    const bool hasNiHaoLoud = HasCandidate(engine.Candidates(), L"泥壕", &nihaoLoudIndex);
    Expect(hasNihao && hasNiHaoLoud, L"nh 同时给出 你好 与 泥壕");
    Expect(hasNihao && hasNiHaoLoud && nihaoIndex < nihaoLoudIndex, L"默认词频下 nh 的 你好 排在 泥壕 之前");

    // 4. 选择 泥壕 3 次后，nh 与 nihao 下 泥壕 均升到首位并带 ×3 徽标
    for (int i = 0; i < 3; ++i) {
        engine.RecordSelection(L"泥壕");
    }
    Expect(engine.UserFrequency(L"泥壕") == 3, L"记录 3 次选词后频次为 3");
    TypeText(engine, L"nh");
    Expect(!engine.Candidates().empty() && engine.Candidates()[0].text == L"泥壕", L"词频覆盖后 nh 首候选为 泥壕");
    Expect(!engine.Candidates().empty() && engine.Candidates()[0].badge == 3, L"首候选徽标为 ×3");
    TypeText(engine, L"nihao");
    Expect(!engine.Candidates().empty() && engine.Candidates()[0].text == L"泥壕", L"词频覆盖后 nihao 首候选为 泥壕");

    // 5. 前缀候选：nih → 你好（前缀）
    slimeworks::ime::PinyinEngine noFreq;
    TypeText(noFreq, L"nih");
    Expect(!noFreq.Candidates().empty() && noFreq.Candidates()[0].text == L"你好", L"nih 前缀输入首候选为 你好");
    {
        size_t idx = 0;
        Expect(HasCandidate(noFreq.Candidates(), L"泥壕", &idx), L"nih 候选中同时存在 泥壕");
    }

    // 6. 多词切分组合：待测（见下）
    slimeworks::ime::PinyinEngine fresh;  // 无词频覆盖，便于断言
    TypeText(fresh, L"nihaoshilaimu");
    Expect(HasCandidate(fresh.Candidates(), L"你好史莱姆"), L"nihaoshilaimu 切分组合出 你好史莱姆");

    // 7. Backspace 与非法字符
    Expect(!fresh.AppendLetter(L'1'), L"数字不进入拼音串");
    Expect(!fresh.AppendLetter(L' '), L"空格不进入拼音串");
    Expect(!fresh.AppendLetter(L'中'), L"汉字不进入拼音串");
    const size_t before = fresh.Preedit().size();
    Expect(fresh.Backspace() && fresh.Preedit().size() == before - 1, L"Backspace 删除末尾字母");
    fresh.Reset();
    Expect(!fresh.IsComposing() && fresh.Candidates().empty(), L"Reset 后组合态与候选清空");

    // 8. 超长输入被上限截断而不是越界
    slimeworks::ime::PinyinEngine longInput;
    TypeText(longInput, L"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa");
    Expect(longInput.Preedit().size() == slimeworks::ime::PinyinEngine::kMaxInputLength, L"拼音串长度受上限保护");

    // 9. 大小写不敏感
    slimeworks::ime::PinyinEngine upper;
    upper.AppendLetter(L'N');
    upper.AppendLetter(L'H');
    Expect(upper.Preedit() == L"nh", L"大写字母转为小写拼音");
    Expect(!upper.Candidates().empty() && upper.Candidates()[0].text == L"你好", L"N H 输入等价于 nh");

    // 10. 预置词频接口
    slimeworks::ime::PinyinEngine seeded;
    seeded.SeedUserFrequency(L"泥壕", 3);
    TypeText(seeded, L"nh");
    Expect(!seeded.Candidates().empty() && seeded.Candidates()[0].text == L"泥壕", L"SeedUserFrequency 注入词频生效");
}

void TestJson() {
    std::printf("[JSON] MiniJson\n");
    slimeworks::json::Value v;
    std::string err;
    const std::string text = R"({
        "schema_version": 1,
        "name": "SlimeWorks 协调",
        "corner": 14.5,
        "enabled": true,
        "extra": null,
        "list": [1, 2, "三", {"k": "v"}],
        "escaped": "a\nb\u4e2d\ud83d\ude00"
    })";
    Expect(slimeworks::json::Parse(text, &v, &err), L"解析合法 JSON");
    Expect(v.IsObject() && v.Find("schema_version") != nullptr, L"对象成员查找");
    double number = 0.0;
    Expect(v.Find("schema_version")->AsNumber(&number) && number == 1.0, L"整数读取");
    Expect(v.Find("corner")->AsNumber(&number) && number == 14.5, L"小数读取");
    std::string str;
    Expect(v.Find("name")->AsString(&str) && str == "SlimeWorks 协调", L"UTF-8 中文读取");
    bool flag = false;
    Expect(v.Find("enabled")->AsBool(&flag) && flag, L"布尔读取");
    Expect(v.Find("extra")->IsNull(), L"null 读取");
    Expect(v.Find("list") != nullptr && v.Find("list")->arrayValue.size() == 4, L"数组读取");
    Expect(v.Find("escaped")->AsString(&str) && str == "a\nb\xe4\xb8\xad\xf0\x9f\x98\x80", L"转义与代理对解码");
    Expect(v.Find("missing") == nullptr, L"缺失成员返回 nullptr");

    slimeworks::json::Value bad;
    Expect(!slimeworks::json::Parse("{\"a\":1,}", &bad, &err), L"拒绝尾随逗号");
    Expect(!slimeworks::json::Parse("{\"a\":1} trailing", &bad, &err), L"拒绝尾随垃圾");
    Expect(!slimeworks::json::Parse("[1,2", &bad, &err), L"拒绝未闭合数组");
    Expect(!slimeworks::json::Parse("{\"a\":\"\\ud800\"}", &bad, &err), L"拒绝孤立代理项");
    std::string deep;
    for (int i = 0; i < 40; ++i) deep.push_back('[');
    for (int i = 0; i < 40; ++i) deep.push_back(']');
    Expect(!slimeworks::json::Parse(deep, &bad, &err), L"拒绝超深嵌套");
    Expect(!err.empty(), L"JSON 解析失败时给出非空错误描述");

    // 主题文件结构：light/dark 两套色板
    const std::string theme = R"({"id":"t","light":{"accent":"#2F8F5B","corner_radius_candidate":14},"dark":{"accent":"#3FAE73"}})";
    slimeworks::json::Value tv;
    Expect(slimeworks::json::Parse(theme, &tv, nullptr), L"解析主题 JSON");
    const slimeworks::json::Value* light = tv.Find("light");
    Expect(light != nullptr && light->Find("accent") != nullptr, L"读取 light.accent");
    Expect(light != nullptr && light->Find("accent")->AsString(&str) && str == "#2F8F5B", L"色值字符串读取");
}

}  // namespace

int main() {
    TestEngine();
    TestJson();
    if (g_failures == 0) {
        std::printf("\n全部自测通过。\n");
        return 0;
    }
    std::printf("\n失败项：%d\n", g_failures);
    return 1;
}
