// 轻量 JSON 解析器（无第三方依赖）
//
// 仅用于读取原生壳需要的只读配置/主题文件（如 native/shared/themes/*.json、
// ime_config.json），因此刻意不实现序列化，也不追求完整 JSON5 特性。
// 约束：输入为 UTF-8；最大嵌套深度 32；拒绝尾随垃圾。
#pragma once

#include <string>
#include <utility>
#include <vector>

namespace slimeworks::json {

class Value {
public:
    enum class Type { Null, Bool, Number, String, Array, Object };

    Type type = Type::Null;
    bool boolValue = false;
    double numberValue = 0.0;
    std::string stringValue;  // UTF-8
    std::vector<Value> arrayValue;
    std::vector<std::pair<std::string, Value>> objectValue;

    /// 对象中查找成员；不存在或自身不是对象时返回 nullptr。
    const Value* Find(const char* key) const;
    const Value* Find(const std::string& key) const;

    bool IsNull() const { return type == Type::Null; }
    bool IsObject() const { return type == Type::Object; }
    bool IsString() const { return type == Type::String; }
    bool IsNumber() const { return type == Type::Number; }
    bool IsBool() const { return type == Type::Bool; }

    /// 便捷读取：类型不匹配时返回 false 且不修改输出。
    bool AsString(std::string* out) const;
    bool AsNumber(double* out) const;
    bool AsBool(bool* out) const;
};

/// 解析 JSON 文本；失败返回 false 并在 error（非空时）写入不含原文的错误描述。
bool Parse(const std::string& text, Value* out, std::string* error = nullptr);

}  // namespace slimeworks::json
