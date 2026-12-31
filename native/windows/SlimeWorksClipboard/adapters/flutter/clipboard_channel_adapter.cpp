// SlimeWorks 剪切板 MethodChannel 适配器实现（Windows Runner 侧）
// 说明见 clipboard_channel_adapter.h；本文件未在 Windows/Flutter 环境中编译验证。
#include "clipboard_channel_adapter.h"

#include <flutter/standard_method_codec.h>

#include <cstdint>
#include <string>
#include <vector>

#include "../../include/SlimeWorksClipboard.h"

namespace {

constexpr char kChannelName[] = "slime_works/clipboard";
constexpr char kBase64Alphabet[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";

std::string Base64Encode(const uint8_t* data, size_t len) {
  std::string out;
  if (data == nullptr || len == 0) {
    return out;
  }
  out.reserve(((len + 2) / 3) * 4);
  size_t i = 0;
  while (i + 2 < len) {
    const uint32_t value = (static_cast<uint32_t>(data[i]) << 16) |
                           (static_cast<uint32_t>(data[i + 1]) << 8) |
                           static_cast<uint32_t>(data[i + 2]);
    out.push_back(kBase64Alphabet[(value >> 18) & 0x3F]);
    out.push_back(kBase64Alphabet[(value >> 12) & 0x3F]);
    out.push_back(kBase64Alphabet[(value >> 6) & 0x3F]);
    out.push_back(kBase64Alphabet[value & 0x3F]);
    i += 3;
  }
  const size_t remaining = len - i;
  if (remaining == 1) {
    const uint32_t value = static_cast<uint32_t>(data[i]) << 16;
    out.push_back(kBase64Alphabet[(value >> 18) & 0x3F]);
    out.push_back(kBase64Alphabet[(value >> 12) & 0x3F]);
    out.push_back('=');
    out.push_back('=');
  } else if (remaining == 2) {
    const uint32_t value = (static_cast<uint32_t>(data[i]) << 16) |
                           (static_cast<uint32_t>(data[i + 1]) << 8);
    out.push_back(kBase64Alphabet[(value >> 18) & 0x3F]);
    out.push_back(kBase64Alphabet[(value >> 12) & 0x3F]);
    out.push_back(kBase64Alphabet[(value >> 6) & 0x3F]);
    out.push_back('=');
  }
  return out;
}

int Base64Value(char c) {
  if (c >= 'A' && c <= 'Z') return c - 'A';
  if (c >= 'a' && c <= 'z') return c - 'a' + 26;
  if (c >= '0' && c <= '9') return c - '0' + 52;
  if (c == '+') return 62;
  if (c == '/') return 63;
  return -1;
}

bool Base64Decode(const std::string& text, std::vector<uint8_t>* out) {
  if (out == nullptr) {
    return false;
  }
  out->clear();
  if (text.empty()) {
    return true;
  }
  if (text.size() % 4 != 0) {
    return false;
  }
  out->reserve((text.size() / 4) * 3);
  for (size_t i = 0; i < text.size(); i += 4) {
    int values[4] = {0, 0, 0, 0};
    int padding = 0;
    for (int j = 0; j < 4; ++j) {
      const char c = text[i + static_cast<size_t>(j)];
      if (c == '=') {
        ++padding;
        values[j] = 0;
      } else {
        const int v = Base64Value(c);
        if (v < 0 || padding > 0) {
          return false;
        }
        values[j] = v;
      }
    }
    if (padding > 2) {
      return false;
    }
    const uint32_t value = (static_cast<uint32_t>(values[0]) << 18) |
                           (static_cast<uint32_t>(values[1]) << 12) |
                           (static_cast<uint32_t>(values[2]) << 6) |
                           static_cast<uint32_t>(values[3]);
    out->push_back(static_cast<uint8_t>((value >> 16) & 0xFF));
    if (padding < 2) {
      out->push_back(static_cast<uint8_t>((value >> 8) & 0xFF));
    }
    if (padding < 1) {
      out->push_back(static_cast<uint8_t>(value & 0xFF));
    }
  }
  return true;
}

int64_t ReadInt64(const flutter::EncodableValue& value) {
  if (const int32_t* v32 = std::get_if<int32_t>(&value)) {
    return static_cast<int64_t>(*v32);
  }
  if (const int64_t* v64 = std::get_if<int64_t>(&value)) {
    return *v64;
  }
  if (const double* vd = std::get_if<double>(&value)) {
    return static_cast<int64_t>(*vd);
  }
  return 0;
}

const flutter::EncodableValue* MapFind(const flutter::EncodableMap* map, const char* key) {
  if (map == nullptr) {
    return nullptr;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  return it == map->end() ? nullptr : &it->second;
}

}  // namespace

ClipboardChannelAdapter::ClipboardChannelAdapter(flutter::BinaryMessenger* messenger) {
  if (messenger == nullptr) {
    return;
  }
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, kChannelName, &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
        HandleMethodCall(call, std::move(result));
      });
}

ClipboardChannelAdapter::~ClipboardChannelAdapter() {
  if (channel_ != nullptr) {
    channel_->SetMethodCallHandler(nullptr);
  }
}

void ClipboardChannelAdapter::HandleMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const flutter::EncodableValue* argument = call.arguments();
  const flutter::EncodableMap* args =
      argument == nullptr ? nullptr : std::get_if<flutter::EncodableMap>(argument);

  if (method == "isClipboardBridgeAvailable") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "readClipboardChange") {
    int64_t since = 0;
    if (const flutter::EncodableValue* value = MapFind(args, "sinceChangeCount")) {
      since = ReadInt64(*value);
    }
    sw_clipboard_item item = {};
    const int32_t status = sw_clipboard_read(&item);
    const int64_t sequence =
        status == SW_CLIP_OK ? static_cast<int64_t>(item.sequence)
                             : static_cast<int64_t>(sw_clipboard_sequence());
    flutter::EncodableMap reply;
    reply[flutter::EncodableValue("changeCount")] = flutter::EncodableValue(sequence);
    if (status == SW_CLIP_OK) {
      if (sequence != since) {
        if (item.kind == SW_CLIP_KIND_TEXT && item.data != nullptr) {
          reply[flutter::EncodableValue("kind")] = flutter::EncodableValue("text");
          reply[flutter::EncodableValue("text")] = flutter::EncodableValue(
              std::string(reinterpret_cast<const char*>(item.data), item.len));
          reply[flutter::EncodableValue("mime")] = flutter::EncodableValue(std::string(item.mime));
        } else if (item.kind == SW_CLIP_KIND_PNG || item.kind == SW_CLIP_KIND_DIB) {
          reply[flutter::EncodableValue("kind")] = flutter::EncodableValue("image");
          reply[flutter::EncodableValue("bytesBase64")] =
              flutter::EncodableValue(Base64Encode(item.data, item.len));
          reply[flutter::EncodableValue("mime")] = flutter::EncodableValue(std::string(item.mime));
        }
      }
      sw_clipboard_free_item(&item);
    } else if (status == SW_CLIP_ERR_SENSITIVE) {
      // 敏感内容：不回传任何数据，由 Dart 侧推进 changeCount 后跳过。
      reply[flutter::EncodableValue("concealed")] = flutter::EncodableValue(true);
    } else if (status == SW_CLIP_ERR_TOO_LARGE) {
      reply[flutter::EncodableValue("tooLarge")] = flutter::EncodableValue(true);
    }
    result->Success(flutter::EncodableValue(reply));
    return;
  }

  if (method == "writeClipboardText") {
    std::string text;
    if (const flutter::EncodableValue* value = MapFind(args, "text")) {
      if (const std::string* s = std::get_if<std::string>(value)) {
        text = *s;
      }
    }
    if (text.empty()) {
      result->Success(flutter::EncodableValue());
      return;
    }
    const int32_t status =
        sw_clipboard_write(SW_CLIP_KIND_TEXT, reinterpret_cast<const uint8_t*>(text.data()), text.size(),
                           "text/plain; charset=utf-8");
    if (status == SW_CLIP_OK) {
      result->Success(flutter::EncodableValue(static_cast<int64_t>(sw_clipboard_sequence())));
    } else {
      result->Success(flutter::EncodableValue());
    }
    return;
  }

  if (method == "writeClipboardImage") {
    std::string base64;
    std::string mime = "image/png";
    if (const flutter::EncodableValue* value = MapFind(args, "bytesBase64")) {
      if (const std::string* s = std::get_if<std::string>(value)) {
        base64 = *s;
      }
    }
    if (const flutter::EncodableValue* value = MapFind(args, "mime")) {
      if (const std::string* s = std::get_if<std::string>(value)) {
        if (!s->empty()) {
          mime = *s;
        }
      }
    }
    std::vector<uint8_t> bytes;
    if (!Base64Decode(base64, &bytes) || bytes.empty()) {
      result->Success(flutter::EncodableValue());
      return;
    }
    // mime 为 image/bmp 时按 CF_DIB/CF_DIBV5 写回；其余按 PNG 注册格式写入。
    const int32_t kind = (mime == "image/bmp") ? SW_CLIP_KIND_DIB : SW_CLIP_KIND_PNG;
    const int32_t status = sw_clipboard_write(kind, bytes.data(), bytes.size(), mime.c_str());
    if (status == SW_CLIP_OK) {
      result->Success(flutter::EncodableValue(static_cast<int64_t>(sw_clipboard_sequence())));
    } else {
      result->Success(flutter::EncodableValue());
    }
    return;
  }

  result->NotImplemented();
}
