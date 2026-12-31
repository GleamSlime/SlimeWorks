#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""SlimeWorks Windows 原生层静态核对（非编译验证）：
1) UTF-8 编码 / 无 BOM / 末尾换行；2) C/C++ 括号配对（字符串/字符/注释感知）；
3) 构建脚本与 CMake 中列出的源文件存在；4) 导出符号一致性；5) 自定义 GUID 唯一性；
6) 主题 Token 名与 JSON 对齐；7) .bat 括号配对与关键健壮性语句。
"""
import os, re, sys, json

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)                      # native/windows
REPO = os.path.dirname(os.path.dirname(ROOT))  # 仓库根目录（native/windows 的上两级）
TSF = os.path.join(ROOT, "SlimeWorksTSF")
CLIP = os.path.join(ROOT, "SlimeWorksClipboard")
SHARED_THEMES = os.path.join(os.path.dirname(ROOT), "shared", "themes")

failures = []
def fail(msg):
    failures.append(msg)
    print("  [FAIL]", msg)
def ok(msg):
    print("  [ok]", msg)

def walk_ext(base, exts):
    out = []
    for dp, dn, fn in os.walk(base):
        for f in fn:
            if os.path.splitext(f)[1].lower() in exts:
                out.append(os.path.join(dp, f))
    return sorted(out)

def check_encoding(paths):
    print("[1] 编码 / BOM / 结尾换行")
    bad = 0
    for p in paths:
        raw = open(p, "rb").read()
        if raw.startswith(b"\xef\xbb\xbf"):
            fail("存在 UTF-8 BOM: %s" % p); bad += 1
        try:
            raw.decode("utf-8")
        except UnicodeDecodeError as e:
            fail("非 UTF-8: %s (%s)" % (p, e)); bad += 1
        if len(raw) > 0 and not raw.endswith(b"\n"):
            fail("缺少结尾换行: %s" % p); bad += 1
        if b"\r\n" in raw:
            fail("包含 CRLF（统一用 LF）: %s" % p); bad += 1
    if bad == 0:
        ok("%d 个文本文件均为 UTF-8(无 BOM)、LF、以换行结尾" % len(paths))

def strip_cpp(code):
    """移除注释与字符串/字符字面量内容（保留括号结构用空串替代），返回 (cleaned, error)。"""
    out = []
    i, n = 0, len(code)
    line = 1
    while i < n:
        c = code[i]
        if c == "\n":
            line += 1; out.append(c); i += 1; continue
        if code.startswith("//", i):
            j = code.find("\n", i)
            if j < 0: j = n
            i = j; continue
        if code.startswith("/*", i):
            j = code.find("*/", i + 2)
            if j < 0: return "".join(out), "未闭合块注释 line %d" % line
            line += code.count("\n", i, j + 2); i = j + 2; continue
        if c == 'R' and code.startswith('R"', i):
            # 原始字符串 R"delim( ... )delim"
            j = code.find("(", i + 2)
            if j < 0:
                return "".join(out), "原始字符串缺少 '(' line %d" % line
            delim = code[i + 2:j]
            close = ")" + delim + '"'
            k = code.find(close, j + 1)
            if k < 0:
                return "".join(out), "未闭合的原始字符串 line %d" % line
            line += code.count("\n", i, k + len(close))
            i = k + len(close)
            out.append('""')
            continue
        if c == '"' or (c in "LuU" and i + 1 < n and code[i+1] in "\"'"):
            # 处理 L"..." u8"..." R"(...)" 等前缀（本工程未用原始字符串，遇到则报出）
            prefix_start = i
            while i < n and code[i] in "LuU":
                i += 1
            if i < n and code[i] in "\"'":
                quote = code[i]; i += 1
                while i < n:
                    if code[i] == "\\":
                        i += 2; continue
                    if code[i] == quote:
                        i += 1; break
                    if code[i] == "\n":
                        return "".join(out), "字符串/字符字面量跨行 line %d" % line
                    i += 1
                out.append('""')
                continue
            # 不是字面量前缀，按普通标识符处理
            i = prefix_start + 1
            out.append(c); continue
        if c == "'":
            i += 1
            while i < n:
                if code[i] == "\\": i += 2; continue
                if code[i] == "'": i += 1; break
                if code[i] == "\n": return "".join(out), "字符字面量跨行 line %d" % line
                i += 1
            out.append("''"); continue
        out.append(c); i += 1
    return "".join(out), None

def check_brackets(paths):
    print("[2] C/C++ 括号配对与 #pragma once")
    bad = 0
    for p in paths:
        code = open(p, encoding="utf-8").read()
        cleaned, err = strip_cpp(code)
        if err:
            fail("%s: %s" % (p, err)); bad += 1; continue
        stack = []
        pairs = {")": "(", "]": "[", "}": "{"}
        line = 1
        for ch in cleaned:
            if ch == "\n": line += 1
            elif ch in "([{":
                stack.append((ch, line))
            elif ch in ")]}":
                if not stack or stack[-1][0] != pairs[ch]:
                    fail("%s: 第 %d 行出现不配对的 '%s'" % (p, line, ch)); bad += 1; break
                stack.pop()
        else:
            if stack:
                fail("%s: 未闭合的 '%s'（第 %d 行）" % (p, stack[-1][0], stack[-1][1])); bad += 1
        if p.endswith(".h") and "#pragma once" not in code and "#ifndef" not in code:
            fail("%s: 缺少 #pragma once 或包含守卫" % p); bad += 1
    if bad == 0:
        ok("%d 个头文件/源文件括号配对，头文件均有 #pragma once 或 include guard" % len(paths))

def check_sources_listed():
    print("[3] 构建脚本/CMake 列出的源文件存在")
    def check_list(label, listed, base, expected_dirs):
        missing = [f for f in listed if not os.path.exists(os.path.join(base, f.replace("\\", "/")))]
        if missing:
            fail("%s 列出但不存在的文件: %s" % (label, missing))
        else:
            ok("%s: %d 个源文件均存在" % (label, len(listed)))
    # TSF .bat
    for bat, expected in (("build_x64.bat", 12), ("build_x86.bat", 12)):
        text = open(os.path.join(TSF, bat), encoding="utf-8").read()
        m = re.search(r"cl .*?/LD (.*?) /link", text, re.S)
        if not m:
            fail("无法从 %s 解析源文件列表" % bat); continue
        srcs = [s for s in m.group(1).split() if s.endswith(".cpp")]
        check_list("TSF/" + bat, srcs, TSF, None)
        if len(srcs) != expected:
            fail("%s 源文件数量 %d != %d" % (bat, len(srcs), expected))
        # 与 src 目录实际 cpp 对比
        actual = sorted(f for f in os.listdir(os.path.join(TSF, "src")) if f.endswith(".cpp"))
        listed = sorted(s.replace("\\", "/").split("/")[-1] for s in srcs)
        if actual != listed:
            fail("%s 源文件列表与 src 目录不一致: 实际=%s 列出=%s" % (bat, actual, listed))
    text = open(os.path.join(TSF, "CMakeLists.txt"), encoding="utf-8").read()
    cm = re.search(r"set\(SW_TSF_SOURCES(.*?)\)", text, re.S)
    if cm:
        srcs = re.findall(r"src/([A-Za-z0-9_]+\.cpp)", cm.group(1))
        check_list("TSF/CMakeLists.txt", ["src/" + s for s in srcs], TSF, None)
        actual = sorted(f for f in os.listdir(os.path.join(TSF, "src")) if f.endswith(".cpp"))
        if sorted(srcs) != actual:
            fail("TSF/CMakeLists.txt 源文件列表与 src 不一致: %s vs %s" % (sorted(srcs), actual))
    else:
        fail("TSF/CMakeLists.txt 未找到 SW_TSF_SOURCES")
    for bat in ("build_x64.bat", "build_x86.bat"):
        text = open(os.path.join(CLIP, bat), encoding="utf-8").read()
        srcs = re.findall(r"(src\\[A-Za-z0-9_]+\.[a-z]+)", text)
        check_list("Clipboard/" + bat, srcs, CLIP, None)
        tools = re.findall(r"(tools\\[A-Za-z0-9_]+\.cpp)", text)
        check_list("Clipboard/" + bat + " (tools)", tools, CLIP, None)
    text = open(os.path.join(CLIP, "CMakeLists.txt"), encoding="utf-8").read()
    srcs = re.findall(r"src/([A-Za-z0-9_]+\.cpp)", text)
    check_list("Clipboard/CMakeLists.txt", ["src/" + s for s in srcs], CLIP, None)

def check_exports():
    print("[4] 导出符号一致性")
    dllmain = open(os.path.join(TSF, "src", "DllMain.cpp"), encoding="utf-8").read()
    for name in ("DllCanUnloadNow", "DllGetClassObject", "DllRegisterServer", "DllUnregisterServer"):
        if ("STDAPI %s(" % name) not in dllmain and ("%s(" % name) not in dllmain:
            fail("DllMain.cpp 缺少 %s 定义" % name)
        for d in ("SlimeWorksTSF64.def", "SlimeWorksTSF32.def"):
            text = open(os.path.join(TSF, "src", d), encoding="utf-8").read()
            if name not in text:
                fail("%s 缺少导出 %s" % (d, name))
    ok("TSF 4 个导出名在 DllMain.cpp 与两份 .def 中一致")
    # x86 .def 修饰名检查
    for sym, deco in (("DllCanUnloadNow", "_DllCanUnloadNow@0"), ("DllGetClassObject", "_DllGetClassObject@12"),
                      ("DllRegisterServer", "_DllRegisterServer@0"), ("DllUnregisterServer", "_DllUnregisterServer@0")):
        if ("%s=%s" % (sym, deco)) not in open(os.path.join(TSF, "src", "SlimeWorksTSF32.def"), encoding="utf-8").read():
            fail("SlimeWorksTSF32.def 缺少映射 %s=%s" % (sym, deco))
    ok("x86 .def 使用显式 __stdcall 修饰名映射（DllGetClassObject 3 参数 → @12）")

    header = open(os.path.join(CLIP, "include", "SlimeWorksClipboard.h"), encoding="utf-8").read()
    decls = re.findall(r"^SW_CLIP_API\s+[A-Za-z0-9_]+\s+(sw_clipboard_[a-z_]+)\s*\(", header, re.M)
    bridge = open(os.path.join(CLIP, "src", "ClipboardBridge.cpp"), encoding="utf-8").read()
    for name in decls:
        if ('extern "C" int32_t %s(' % name) not in bridge and ('extern "C" void %s(' % name) not in bridge \
           and ('extern "C" uint64_t %s(' % name) not in bridge and ('extern "C" uint32_t %s(' % name) not in bridge:
            fail("ClipboardBridge.cpp 缺少 %s 定义" % name)
        if ("%s(" % name) not in bridge:
            fail("ClipboardBridge.cpp 未引用 %s" % name)
    defs = re.findall(r'^extern "C" [A-Za-z0-9_]+\s+(sw_clipboard_[a-z_]+)\s*\(', bridge, re.M)
    extra = sorted(set(defs) - set(decls))
    if extra:
        fail("ClipboardBridge.cpp 定义了头文件未声明的导出: %s" % extra)
    ok("Clipboard ABI: 头文件声明 %d 个函数，cpp 定义 %d 个，名称一一对应" % (len(decls), len(defs)))
    # probe / adapter 只使用已声明符号
    for rel in ("tools/ClipboardProbe.cpp", "adapters/flutter/clipboard_channel_adapter.cpp"):
        text = open(os.path.join(CLIP, rel), encoding="utf-8").read()
        used = sorted(set(re.findall(r"\b(sw_clipboard_[a-z_]+)\s*\(", text)) - {"sw_clipboard_callback"})
        unknown = [u for u in used if u not in decls]
        if unknown:
            fail("%s 使用了未声明的符号: %s" % (rel, unknown))
        else:
            ok("%s 使用的 %d 个 sw_clipboard_* 符号均在头文件中声明" % (rel, len(used)))
    # Dart 契约字段
    adapter = open(os.path.join(CLIP, "adapters/flutter/clipboard_channel_adapter.cpp"), encoding="utf-8").read()
    for method in ("isClipboardBridgeAvailable", "readClipboardChange", "writeClipboardText", "writeClipboardImage"):
        if ('method == "%s"' % method) not in adapter:
            fail("Flutter 适配器缺少方法 %s" % method)
    for field in ("changeCount", "kind", "text", "bytesBase64", "mime", "concealed", "tooLarge", "sinceChangeCount"):
        if ('"%s"' % field) not in adapter:
            fail("Flutter 适配器缺少字段 %s" % field)
    dart_path = os.path.join(REPO, "lib", "core", "services", "clipboard_platform_bridge.dart")
    if not os.path.exists(dart_path):
        fail("找不到 Dart 侧 clipboard_platform_bridge.dart（契约核对跳过）")
        dart = ""
    else:
        dart = open(dart_path, encoding="utf-8").read()
    for method in ("isClipboardBridgeAvailable", "readClipboardChange", "writeClipboardText", "writeClipboardImage"):
        if ("'%s'" % method) not in dart:
            fail("Dart 侧 bridge 不再包含方法 %s（适配器契约需同步）" % method)
    for field in ("changeCount", "kind", "text", "bytesBase64", "mime", "concealed", "tooLarge", "sinceChangeCount"):
        if ("'%s'" % field) not in dart:
            fail("Dart 侧 bridge 不再包含字段 %s（适配器契约需同步）" % field)
    ok("Flutter 适配器的方法名/字段与 Dart clipboard_platform_bridge.dart 一致（4 方法 + 8 字段）")

def check_guids():
    print("[5] GUID 唯一性与格式")
    text = open(os.path.join(TSF, "src", "SlimeGuids.h"), encoding="utf-8").read()
    guids = re.findall(r"DEFINE_GUID\((\w+),\s*(0x[0-9a-fA-F]+),\s*(0x[0-9a-fA-F]+),\s*(0x[0-9a-fA-F]+),\s*((?:0x[0-9a-fA-F]+,\s*){7}0x[0-9a-fA-F]+)\)", text)
    seen = {}
    for name, a, b, c, rest in guids:
        key = (a.lower(), b.lower(), c.lower(), rest.lower().replace(" ", ""))
        if key in seen:
            fail("GUID 重复: %s 与 %s" % (name, seen[key]))
        seen[key] = name
    if len(guids) < 30:
        fail("GUID 数量异常: %d" % len(guids))
    ok("SlimeGuids.h 中 %d 个 GUID 值全部唯一（自定义 3 个 + 系统接口/CLSID/类别/属性）" % len(guids))
    # 与文档中引用的自定义 GUID 字符串一致性
    def fmt(a, b, c, rest):
        parts = [a, b, c] + [x.strip() for x in rest.split(",")]
        hexes = [p[2:] for p in parts]
        hexes[0] = hexes[0].zfill(8); hexes[1] = hexes[1].zfill(4); hexes[2] = hexes[2].zfill(4)
        hexes = [h.zfill(2) for h in hexes]
        return "{%s-%s-%s-%s-%s}" % (hexes[0].upper(), hexes[1].upper(), hexes[2].upper(),
                                     "".join(hexes[3:5]).upper(), "".join(hexes[5:]).upper())
    for name, a, b, c, rest in guids:
        if name in ("kCLSID_SlimeWorksTextService", "kGUID_SlimeWorksProfile"):
            g = fmt(a, b, c, rest)
            print("     %s = %s" % (name, g))
            short = g[:13]  # 例如 {7C1E4B2A-9D3F
            for doc in ("README.md", "SlimeWorksTSF/README.md"):
                content = open(os.path.join(ROOT, doc), encoding="utf-8").read()
                if short not in content:
                    fail("文档 %s 未引用 %s 的 GUID 前缀 %s" % (doc, name, short))
    ok("文档中引用的 CLSID / profile GUID 与 SlimeGuids.h 一致")

def check_theme_tokens():
    print("[6] 主题 Token 与共享 JSON 对齐")
    theme_cpp = open(os.path.join(TSF, "src", "Theme.cpp"), encoding="utf-8").read()
    keys = re.findall(r'applyColor\("([a-z_]+)"', theme_cpp) + re.findall(r'applyRadius\("([a-z_]+)"', theme_cpp)
    for fn in ("slime_works.json", "black_cat_pink.json"):
        data = json.load(open(os.path.join(SHARED_THEMES, fn), encoding="utf-8"))
        for mode in ("light", "dark"):
            for k in keys:
                if k not in data[mode]:
                    fail("%s.%s 缺少 Token %s" % (fn, mode, k))
            # 反向：JSON 有但 Theme.cpp 未读取的 Token（仅提示）
        props = set(re.findall(r"^    [A-Za-z_]+ '([A-Za-z0-9_]+)'", open(os.path.join(SHARED_THEMES, fn), encoding="utf-8").read(), re.M))
    ok("Theme.cpp 读取的 %d 个 Token（%s）在两份主题 JSON 的 light/dark 中均存在" % (len(keys), ", ".join(keys)))
    # ime_config.json 字段
    contract_path = os.path.join(REPO, "lib", "core", "services", "ime", "ime_shared_contract.dart")
    contract = open(contract_path, encoding="utf-8").read() if os.path.exists(contract_path) else ""
    for key in ("skin_id",):
        if ("'%s'" % key) not in contract or ('"%s"' % key) not in theme_cpp:
            fail("配置字段 %s 未在契约与 Theme.cpp 中同时出现" % key)
    ok("ime_config.json 的 skin_id 字段与 Dart ImeSharedConfig 契约一致")

def check_bat():
    print("[7] .bat 脚本健壮性")
    for base in (TSF, CLIP):
        for f in sorted(os.listdir(base)):
            if not f.endswith(".bat"):
                continue
            p = os.path.join(base, f)
            text = open(p, encoding="utf-8").read()
            lines = text.splitlines()
            if not lines[0].startswith("@echo off"):
                fail("%s 第一行不是 @echo off" % f)
            if "setlocal enabledelayedexpansion" not in text:
                fail("%s 缺少 setlocal enabledelayedexpansion" % f)
            if "chcp 65001" not in text:
                fail("%s 缺少 chcp 65001（中文回显需要）" % f)
            if "pushd \"%~dp0\"" not in text or "popd" not in text:
                fail("%s 缺少 pushd \"%~dp0\" / popd" % f)
            # 去掉 rem 行与 echo 内容中的括号做粗配对
            depth = 0
            for idx, ln in enumerate(lines, 1):
                s = ln.strip()
                if s.lower().startswith("rem ") or s == "rem":
                    continue
                # echo 行内部的括号按字面处理，不参与 cmd 块配对
                if s.lower().startswith("echo"):
                    continue
                depth += ln.count("(") - ln.count(")")
                if depth < 0:
                    fail("%s 第 %d 行括号提前闭合" % (f, idx)); break
            else:
                if depth != 0:
                    fail("%s 括号净深度 %d != 0" % (f, depth))
            ok("%s: %d 行，结构检查通过" % (f, len(lines)))
    reg = open(os.path.join(TSF, "register.bat"), encoding="utf-8").read()
    for needle in ("net session", "regsvr32", "SysWOW64", "errorlevel 1", "exit /b 1"):
        if needle not in reg:
            fail("register.bat 缺少关键字: %s" % needle)
    if "regsvr32.exe\" /s /u" not in open(os.path.join(TSF, "unregister.bat"), encoding="utf-8").read():
        fail("unregister.bat 未使用 regsvr32 /u")
    ok("register.bat/unregister.bat 含管理员检查、x86 SysWOW64 处理与失败回显")

def main():
    print("仓库根目录:", REPO)
    cpp_files = walk_ext(TSF, {".cpp", ".h"}) + walk_ext(CLIP, {".cpp", ".h"})
    txt_files = cpp_files + walk_ext(TSF, {".bat", ".txt", ".md", ".def"}) + walk_ext(CLIP, {".bat", ".md"}) + \
                [os.path.join(ROOT, "README.md")] + \
                [os.path.join(ROOT, d, "CMakeLists.txt") for d in ("SlimeWorksTSF", "SlimeWorksClipboard")]
    txt_files = sorted(set(txt_files))
    check_encoding(txt_files)
    check_brackets(cpp_files)
    check_sources_listed()
    check_exports()
    check_guids()
    check_theme_tokens()
    check_bat()
    print()
    if failures:
        print("静态核对失败 %d 项" % len(failures))
        return 1
    print("静态核对全部通过（仅静态检查，不代表 Windows 编译/运行验证）")
    return 0

sys.exit(main())
