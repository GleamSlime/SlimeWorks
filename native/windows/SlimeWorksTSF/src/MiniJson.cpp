// 轻量 JSON 解析器实现（只读、无第三方依赖、递归深度受限）
#include "MiniJson.h"

#include <cerrno>
#include <cstdlib>
#include <cstring>

namespace slimeworks::json {
namespace {

constexpr int kMaxDepth = 32;
constexpr size_t kMaxInputBytes = 1024 * 1024;  // 配置/主题文件上限 1MB

class Parser {
public:
    Parser(const std::string& text) : m_text(text) {}

    bool ParseDocument(Value* out, std::string* error) {
        SkipWhitespace();
        bool ok = ParseValue(out, 0);
        if (ok) {
            SkipWhitespace();
            if (m_pos != m_text.size()) {
                ok = Fail("存在多余内容");
            }
        }
        if (!ok && error != nullptr) {
            *error = m_error;
        }
        return ok;
    }

private:
    bool Fail(const char* message) {
        if (m_error.empty()) {
            m_error = message;
        }
        return false;
    }

    void SkipWhitespace() {
        while (m_pos < m_text.size()) {
            const char c = m_text[m_pos];
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
                ++m_pos;
            } else {
                break;
            }
        }
    }

    bool ParseValue(Value* out, int depth) {
        if (depth > kMaxDepth) {
            return Fail("嵌套层级过深");
        }
        if (m_pos >= m_text.size()) {
            return Fail("意外的输入结束");
        }
        const char c = m_text[m_pos];
        switch (c) {
            case '{':
                return ParseObject(out, depth);
            case '[':
                return ParseArray(out, depth);
            case '"':
                out->type = Value::Type::String;
                return ParseString(&out->stringValue);
            case 't':
                return ParseLiteral("true", Value::Type::Bool, true, out);
            case 'f':
                return ParseLiteral("false", Value::Type::Bool, false, out);
            case 'n':
                return ParseLiteral("null", Value::Type::Null, false, out);
            default:
                if (c == '-' || (c >= '0' && c <= '9')) {
                    return ParseNumber(out);
                }
                return Fail("无法识别的值");
        }
    }

    bool ParseLiteral(const char* literal, Value::Type type, bool boolValue, Value* out) {
        const size_t len = std::strlen(literal);
        if (m_text.compare(m_pos, len, literal) != 0) {
            return Fail("无法识别的字面量");
        }
        m_pos += len;
        out->type = type;
        out->boolValue = boolValue;
        return true;
    }

    bool ParseNumber(Value* out) {
        const size_t start = m_pos;
        if (m_pos < m_text.size() && m_text[m_pos] == '-') {
            ++m_pos;
        }
        // 整数部分：0 或 [1-9][0-9]*
        if (m_pos >= m_text.size() || m_text[m_pos] < '0' || m_text[m_pos] > '9') {
            return Fail("数字格式错误");
        }
        if (m_text[m_pos] == '0') {
            ++m_pos;
        } else {
            while (m_pos < m_text.size() && m_text[m_pos] >= '0' && m_text[m_pos] <= '9') {
                ++m_pos;
            }
        }
        if (m_pos < m_text.size() && m_text[m_pos] == '.') {
            ++m_pos;
            if (m_pos >= m_text.size() || m_text[m_pos] < '0' || m_text[m_pos] > '9') {
                return Fail("数字小数部分错误");
            }
            while (m_pos < m_text.size() && m_text[m_pos] >= '0' && m_text[m_pos] <= '9') {
                ++m_pos;
            }
        }
        if (m_pos < m_text.size() && (m_text[m_pos] == 'e' || m_text[m_pos] == 'E')) {
            ++m_pos;
            if (m_pos < m_text.size() && (m_text[m_pos] == '+' || m_text[m_pos] == '-')) {
                ++m_pos;
            }
            if (m_pos >= m_text.size() || m_text[m_pos] < '0' || m_text[m_pos] > '9') {
                return Fail("数字指数部分错误");
            }
            while (m_pos < m_text.size() && m_text[m_pos] >= '0' && m_text[m_pos] <= '9') {
                ++m_pos;
            }
        }
        const std::string token = m_text.substr(start, m_pos - start);
        errno = 0;
        char* end = nullptr;
        const double number = std::strtod(token.c_str(), &end);
        if (end == token.c_str() || errno == ERANGE) {
            return Fail("数字超出范围");
        }
        out->type = Value::Type::Number;
        out->numberValue = number;
        return true;
    }

    static void AppendUtf8(std::string* out, unsigned int codePoint) {
        if (codePoint <= 0x7F) {
            out->push_back(static_cast<char>(codePoint));
        } else if (codePoint <= 0x7FF) {
            out->push_back(static_cast<char>(0xC0 | ((codePoint >> 6) & 0x1F)));
            out->push_back(static_cast<char>(0x80 | (codePoint & 0x3F)));
        } else if (codePoint <= 0xFFFF) {
            out->push_back(static_cast<char>(0xE0 | ((codePoint >> 12) & 0x0F)));
            out->push_back(static_cast<char>(0x80 | ((codePoint >> 6) & 0x3F)));
            out->push_back(static_cast<char>(0x80 | (codePoint & 0x3F)));
        } else {
            out->push_back(static_cast<char>(0xF0 | ((codePoint >> 18) & 0x07)));
            out->push_back(static_cast<char>(0x80 | ((codePoint >> 12) & 0x3F)));
            out->push_back(static_cast<char>(0x80 | ((codePoint >> 6) & 0x3F)));
            out->push_back(static_cast<char>(0x80 | (codePoint & 0x3F)));
        }
    }

    bool ParseHex4(unsigned int* out) {
        if (m_pos + 4 > m_text.size()) {
            return Fail("转义序列不完整");
        }
        unsigned int value = 0;
        for (int i = 0; i < 4; ++i) {
            const char c = m_text[m_pos + static_cast<size_t>(i)];
            value <<= 4;
            if (c >= '0' && c <= '9') {
                value |= static_cast<unsigned int>(c - '0');
            } else if (c >= 'a' && c <= 'f') {
                value |= static_cast<unsigned int>(c - 'a' + 10);
            } else if (c >= 'A' && c <= 'F') {
                value |= static_cast<unsigned int>(c - 'A' + 10);
            } else {
                return Fail("转义序列包含非法字符");
            }
        }
        m_pos += 4;
        *out = value;
        return true;
    }

    bool ParseString(std::string* out) {
        if (m_pos >= m_text.size() || m_text[m_pos] != '"') {
            return Fail("缺少字符串起始引号");
        }
        ++m_pos;
        out->clear();
        while (m_pos < m_text.size()) {
            const unsigned char c = static_cast<unsigned char>(m_text[m_pos]);
            if (c == '"') {
                ++m_pos;
                return true;
            }
            if (c == '\\') {
                ++m_pos;
                if (m_pos >= m_text.size()) {
                    return Fail("转义序列不完整");
                }
                const char esc = m_text[m_pos++];
                switch (esc) {
                    case '"': out->push_back('"'); break;
                    case '\\': out->push_back('\\'); break;
                    case '/': out->push_back('/'); break;
                    case 'b': out->push_back('\b'); break;
                    case 'f': out->push_back('\f'); break;
                    case 'n': out->push_back('\n'); break;
                    case 'r': out->push_back('\r'); break;
                    case 't': out->push_back('\t'); break;
                    case 'u': {
                        unsigned int unit = 0;
                        if (!ParseHex4(&unit)) {
                            return false;
                        }
                        unsigned int codePoint = unit;
                        // UTF-16 代理对合成
                        if (unit >= 0xD800 && unit <= 0xDBFF) {
                            if (m_pos + 2 <= m_text.size() && m_text[m_pos] == '\\' && m_text[m_pos + 1] == 'u') {
                                m_pos += 2;
                                unsigned int low = 0;
                                if (!ParseHex4(&low)) {
                                    return false;
                                }
                                if (low < 0xDC00 || low > 0xDFFF) {
                                    return Fail("代理对不合法");
                                }
                                codePoint = 0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00);
                            } else {
                                return Fail("代理对不完整");
                            }
                        } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
                            return Fail("孤立低代理项");
                        }
                        AppendUtf8(out, codePoint);
                        break;
                    }
                    default:
                        return Fail("未知转义字符");
                }
                continue;
            }
            if (c < 0x20) {
                return Fail("字符串包含未转义控制字符");
            }
            out->push_back(static_cast<char>(c));
            ++m_pos;
        }
        return Fail("字符串未闭合");
    }

    bool ParseArray(Value* out, int depth) {
        ++m_pos;  // '['
        out->type = Value::Type::Array;
        out->arrayValue.clear();
        SkipWhitespace();
        if (m_pos < m_text.size() && m_text[m_pos] == ']') {
            ++m_pos;
            return true;
        }
        while (true) {
            SkipWhitespace();
            Value item;
            if (!ParseValue(&item, depth + 1)) {
                return false;
            }
            out->arrayValue.push_back(std::move(item));
            SkipWhitespace();
            if (m_pos >= m_text.size()) {
                return Fail("数组未闭合");
            }
            if (m_text[m_pos] == ',') {
                ++m_pos;
                continue;
            }
            if (m_text[m_pos] == ']') {
                ++m_pos;
                return true;
            }
            return Fail("数组分隔符错误");
        }
    }

    bool ParseObject(Value* out, int depth) {
        ++m_pos;  // '{'
        out->type = Value::Type::Object;
        out->objectValue.clear();
        SkipWhitespace();
        if (m_pos < m_text.size() && m_text[m_pos] == '}') {
            ++m_pos;
            return true;
        }
        while (true) {
            SkipWhitespace();
            if (m_pos >= m_text.size() || m_text[m_pos] != '"') {
                return Fail("对象键必须是字符串");
            }
            std::string key;
            if (!ParseString(&key)) {
                return false;
            }
            SkipWhitespace();
            if (m_pos >= m_text.size() || m_text[m_pos] != ':') {
                return Fail("对象缺少冒号");
            }
            ++m_pos;
            SkipWhitespace();
            Value value;
            if (!ParseValue(&value, depth + 1)) {
                return false;
            }
            out->objectValue.emplace_back(std::move(key), std::move(value));
            SkipWhitespace();
            if (m_pos >= m_text.size()) {
                return Fail("对象未闭合");
            }
            if (m_text[m_pos] == ',') {
                ++m_pos;
                continue;
            }
            if (m_text[m_pos] == '}') {
                ++m_pos;
                return true;
            }
            return Fail("对象分隔符错误");
        }
    }

    const std::string& m_text;
    size_t m_pos = 0;
    std::string m_error;
};

}  // namespace

const Value* Value::Find(const char* key) const {
    if (type != Type::Object || key == nullptr) {
        return nullptr;
    }
    for (const auto& kv : objectValue) {
        if (kv.first == key) {
            return &kv.second;
        }
    }
    return nullptr;
}

const Value* Value::Find(const std::string& key) const {
    return Find(key.c_str());
}

bool Value::AsString(std::string* out) const {
    if (type != Type::String || out == nullptr) {
        return false;
    }
    *out = stringValue;
    return true;
}

bool Value::AsNumber(double* out) const {
    if (type != Type::Number || out == nullptr) {
        return false;
    }
    *out = numberValue;
    return true;
}

bool Value::AsBool(bool* out) const {
    if (type != Type::Bool || out == nullptr) {
        return false;
    }
    *out = boolValue;
    return true;
}

bool Parse(const std::string& text, Value* out, std::string* error) {
    if (out == nullptr) {
        if (error != nullptr) {
            *error = "输出指针为空";
        }
        return false;
    }
    *out = Value();
    if (text.size() > kMaxInputBytes) {
        if (error != nullptr) {
            *error = "输入超过大小上限";
        }
        return false;
    }
    Parser parser(text);
    return parser.ParseDocument(out, error);
}

}  // namespace slimeworks::json
