#!/usr/bin/env python3
"""Widget 发布签名配置与构建后校验。

子命令：
  install-profiles        安装并校验主 App / Widget 两个 iOS profile。
  configure-ios-project   在 CI 检出副本中按 target 写 Manual 签名设置。
  write-export-options    生成包含主 App 与 Widget 的 ExportOptions.plist。
  check-source            校验仓库中的正式 entitlement（不是签名结果）。
  verify-app              校验 .app / .ipa / .dmg。

verify-app 的 static 模式只检查嵌入位置、Bundle ID、Info.plist、版本与架构，
明确不验证 codesign、实际 entitlement 或 provisioning profile；signed 模式
才检查这些发布门禁。脚本不打印 profile 正文、证书或私钥。
"""

from __future__ import annotations

import argparse
import base64
import datetime as dt
import os
import pathlib
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import time
import zipfile
from typing import Iterable

MAIN_BUNDLE_ID = "com.gleamslime.works"
WIDGET_BUNDLE_ID = "com.gleamslime.works.widgets"
KEYBOARD_BUNDLE_ID = "com.gleamslime.works.ime.ios.keyboard"
DEFAULT_TEAM_ID = "768STVFH48"
APP_GROUP_KEY = "com.apple.security.application-groups"
KEYCHAIN_GROUP_KEY = "keychain-access-groups"
EXPECTED_GROUPS = {
    "ios": "group.com.gleamslime.works.widgets",
    "macos": "768STVFH48.group.com.gleamslime.works.widgets",
}
EXPECTED_KEYCHAIN_GROUP = "768STVFH48.com.gleamslime.works.shared"
IOS_SOURCE_KEYCHAIN_GROUP = "$(AppIdentifierPrefix)com.gleamslime.works.shared"
IOS_RUNNER_TARGET_ID = "97C146ED1CF9000F007C117D"
IOS_WIDGET_DEPENDENCY_ID = "B6F00082D8B824FD7942B034"
IOS_EMBED_EXTENSIONS_PHASE_ID = "95541768B8D31C1D780B9C73"
IOS_WIDGET_DISABLED_ENTITLEMENTS = "Runner/CIWithoutWidget.entitlements"
IOS_KEYBOARD_SOURCE_ENTITLEMENTS = (
    "native/ios-keyboard/SlimeWorksKeyboard/SlimeWorksKeyboard.entitlements"
)
IOS_KEYBOARD_PROJECT_ENTITLEMENTS = (
    "../native/ios-keyboard/SlimeWorksKeyboard/SlimeWorksKeyboard.entitlements"
)
IOS_KEYBOARD_DEPENDENCY_ID = "C6101BA8F90EB746104EB79F"
IOS_KEYBOARD_EMBED_BUILD_FILE_ID = "83318C9B95ED5A5EE2E55366"
IOS_WIDGET_EMBED_BUILD_FILE_ID = "F71C2E5B387A0D097E63C519"
MACOS_RUNNER_TARGET_ID = "33CC10EC2044A3C60003C045"
MACOS_WIDGET_DEPENDENCY_ID = "70A168DAAB51636F24A1682F"
MACOS_EMBED_EXTENSIONS_PHASE_ID = "8CE0F54D631E559402229AAE"
WIDGET_POINT_ID = "com.apple.widgetkit-extension"
KEYBOARD_POINT_ID = "com.apple.keyboard-service"

ROOT = pathlib.Path(__file__).resolve().parents[2]


def _widget_enabled(env_name: str, default: bool) -> bool:
    raw = os.environ.get(env_name)
    value = (raw if raw is not None else str(default)).strip().lower()
    if value in {"1", "true", "yes", "on"}:
        return True
    if value in {"0", "false", "no", "off"}:
        return False
    fail(f"{env_name} 只能是 true/false，实际为 {value!r}")


def ios_widget_enabled() -> bool:
    """iOS Widget 发布开关；关闭只影响 CI 临时工程，不删除仓库源码。"""
    return _widget_enabled("IOS_WIDGET_ENABLED", True)


def ios_keyboard_enabled() -> bool:
    """iOS 输入法扩展发布开关；关闭只影响 CI 临时工程，不删除仓库源码。"""
    return _widget_enabled("IOS_KEYBOARD_ENABLED", True)


def macos_widget_enabled() -> bool:
    """macOS 自签发布暂不携带需要 provisioning profile 的 Widget。"""
    return _widget_enabled("MACOS_WIDGET_ENABLED", False)


class ValidationError(RuntimeError):
    pass


def fail(message: str) -> None:
    raise ValidationError(message)


def run(
    args: Iterable[str],
    *,
    check: bool = True,
    capture_output: bool = True,
) -> subprocess.CompletedProcess:
    result = subprocess.run(
        [str(arg) for arg in args],
        text=False if args[0] in {"security", "codesign"} else True,
        stdout=subprocess.PIPE if capture_output else None,
        stderr=subprocess.PIPE if capture_output else None,
    )
    if check and result.returncode != 0:
        stderr = result.stderr
        if isinstance(stderr, bytes):
            stderr = stderr.decode("utf-8", "replace")
        detail = (stderr or "").strip()[-1200:]
        fail(f"命令失败 ({result.returncode}): {' '.join(map(str, args))}\n{detail}")
    return result


def load_plist(path: pathlib.Path) -> dict:
    try:
        with path.open("rb") as handle:
            value = plistlib.load(handle)
    except (OSError, plistlib.InvalidFileException) as exc:
        fail(f"无法读取 plist：{path}: {exc}")
    if not isinstance(value, dict):
        fail(f"plist 根节点不是字典：{path}")
    return value


def decode_profile(path: pathlib.Path) -> dict:
    result = run(["security", "cms", "-D", "-i", path])
    try:
        value = plistlib.loads(result.stdout)
    except plistlib.InvalidFileException as exc:
        fail(f"描述文件解码失败：{path}: {exc}")
    if not isinstance(value, dict):
        fail(f"描述文件根节点不是字典：{path}")
    return value


def _profile_value(profile: dict, key: str) -> str:
    value = profile.get(key)
    return value.strip() if isinstance(value, str) and value.strip() else ""


def validate_profile(
    profile: dict,
    *,
    role: str,
    team_id: str,
    bundle_id: str,
    expected_group: str,
) -> tuple[str, str]:
    name = _profile_value(profile, "Name")
    uuid = _profile_value(profile, "UUID")
    if not name or not uuid:
        fail(f"{role} profile 缺少 Name/UUID")
    if not re.fullmatch(
        r"[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-"
        r"[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}",
        uuid,
    ):
        fail(f"{role} profile UUID 格式异常，拒绝作为文件名使用：{uuid!r}")

    teams = profile.get("TeamIdentifier") or []
    if team_id and team_id not in teams:
        fail(f"{role} profile {name} 的 TeamIdentifier 不含 {team_id}: {teams}")

    expiry = profile.get("ExpirationDate")
    if not isinstance(expiry, dt.datetime):
        fail(f"{role} profile {name} 缺少 ExpirationDate")
    if expiry.tzinfo is None:
        expiry = expiry.replace(tzinfo=dt.timezone.utc)
    if expiry <= dt.datetime.now(dt.timezone.utc):
        fail(f"{role} profile {name} 已过期：{expiry.isoformat()}")

    entitlements = profile.get("Entitlements")
    if not isinstance(entitlements, dict):
        fail(f"{role} profile {name} 缺少 Entitlements")

    app_id = str(entitlements.get("application-identifier", ""))
    expected_app_id = f"{team_id}.{bundle_id}"
    if app_id != expected_app_id:
        fail(
            f"{role} profile {name} 的 application-identifier 不匹配："
            f"{app_id!r} != {expected_app_id!r}"
        )

    groups = entitlements.get(APP_GROUP_KEY) or []
    if expected_group and expected_group not in groups:
        fail(
            f"{role} profile {name} 未授权 App Group {expected_group}；"
            f"实际授权={groups}"
        )

    keychain_groups = entitlements.get(KEYCHAIN_GROUP_KEY) or []
    # 普通显式 App ID 在 Apple 网页端没有单独的 Keychain Sharing 开关；
    # 新 profile 通常写入 <TeamID>.*，表示允许此前缀下的 keychain group。
    # 不能要求 profile 逐项列出 ...shared，但也不能接受其他 Team 的通配组。
    allowed_keychain_groups = {EXPECTED_KEYCHAIN_GROUP}
    if team_id:
        allowed_keychain_groups.add(f"{team_id}.*")
    if expected_group and not allowed_keychain_groups.intersection(keychain_groups):
        fail(
            f"{role} profile {name} 未授权 Keychain group "
            f"{EXPECTED_KEYCHAIN_GROUP} 或 Team 通配组；实际授权={keychain_groups}"
        )

    print(
        f"✅ {role} profile: Name={name}; UUID={uuid}; "
        f"过期={expiry.isoformat()}; AppID={app_id}; "
        f"AppGroup={expected_group or 'disabled'}"
    )
    return name, uuid


def github_env(path: str | None, values: dict[str, str]) -> None:
    if not path:
        return
    with pathlib.Path(path).open("a", encoding="utf-8") as handle:
        for key, value in values.items():
            if "\n" in value or "\r" in value:
                fail(f"GitHub output 值含换行：{key}")
            handle.write(f"{key}={value}\n")


def install_profiles(args: argparse.Namespace) -> None:
    team_id = args.team_id or os.environ.get("IOS_TEAM_ID") or DEFAULT_TEAM_ID
    expected_group = EXPECTED_GROUPS["ios"]
    profiles: dict[str, tuple[str, str]] = {}
    pp_dir = pathlib.Path.home() / "Library/MobileDevice/Provisioning Profiles"
    xcode_dir = pathlib.Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
    pp_dir.mkdir(parents=True, exist_ok=True)
    xcode_dir.mkdir(parents=True, exist_ok=True)
    work_dir = pathlib.Path(args.work_dir)
    work_dir.mkdir(parents=True, exist_ok=True)

    widget_enabled = ios_widget_enabled()
    keyboard_enabled = ios_keyboard_enabled()
    roles = [("main", args.main_env, args.main_bundle_id)]
    if widget_enabled:
        roles.append(("widget", args.widget_env, args.widget_bundle_id))
    else:
        print("ℹ️ IOS_WIDGET_ENABLED=false：跳过 Widget profile 与 App Group 校验")
    if keyboard_enabled:
        keyboard_env = getattr(args, "keyboard_env", "") or "IOS_KEYBOARD_PROVISIONING_PROFILE"
        keyboard_bundle_id = getattr(args, "keyboard_bundle_id", KEYBOARD_BUNDLE_ID)
        roles.append(("keyboard", keyboard_env, keyboard_bundle_id))
    else:
        print("ℹ️ IOS_KEYBOARD_ENABLED=false：跳过键盘扩展 profile 校验")

    for role, env_name, bundle_id in roles:
        raw = os.environ.get(env_name, "")
        if not raw.strip():
            fail(f"缺少 Secret {env_name}；Widget 发布需要独立的 {WIDGET_BUNDLE_ID} profile")
        try:
            contents = base64.b64decode("".join(raw.split()), validate=True)
        except Exception as exc:
            fail(f"{env_name} 不是合法的单行 base64 mobileprovision：{exc}")

        source = work_dir / f"{role}.mobileprovision"
        source.write_bytes(contents)
        os.chmod(source, 0o600)
        profile = decode_profile(source)
        share_group_enabled = widget_enabled or keyboard_enabled
        name, uuid = validate_profile(
            profile,
            role=role,
            team_id=team_id,
            bundle_id=bundle_id,
            expected_group=expected_group if share_group_enabled else None,
        )
        # Xcode 与 Flutter 查找 profile 的目录不同，两处都按 UUID 安装。
        for directory in (pp_dir, xcode_dir):
            destination = directory / f"{uuid}.mobileprovision"
            shutil.copyfile(source, destination)
            os.chmod(destination, 0o600)
        profiles[role] = (name, uuid)
        source.unlink()

    main_name, main_uuid = profiles["main"]
    env_values = {
        "IOS_MAIN_PROFILE_NAME": main_name,
        "IOS_MAIN_PROFILE_UUID": main_uuid,
        "IOS_WIDGET_ENABLED": "true" if widget_enabled else "false",
        # 兼容旧步骤名称；新步骤应使用明确的 MAIN/WIDGET 变量。
        "PP_NAME": main_name,
        "PP_UUID": main_uuid,
    }
    if widget_enabled:
        widget_name, widget_uuid = profiles["widget"]
        env_values.update(
            {
                "IOS_WIDGET_PROFILE_NAME": widget_name,
                "IOS_WIDGET_PROFILE_UUID": widget_uuid,
            }
        )
    if keyboard_enabled:
        keyboard_name, keyboard_uuid = profiles["keyboard"]
        env_values.update(
            {
                "IOS_KEYBOARD_PROFILE_NAME": keyboard_name,
                "IOS_KEYBOARD_PROFILE_UUID": keyboard_uuid,
            }
        )
    github_env(args.github_env, env_values)


def _escape_pbx(value: str) -> str:
    return value.replace("\\", "\\\\").replace('"', '\\"')


def _set_scalar_setting(block: str, key: str, value: str) -> str:
    rendered = f'{key} = "{_escape_pbx(value)}";'
    pattern = re.compile(rf"^(?P<indent>[ \t]*){re.escape(key)}\s*=\s*[^;]*;[^\n]*$", re.MULTILINE)
    if pattern.search(block):
        return pattern.sub(
            lambda match: f"{match.group('indent')}{rendered}", block, count=1
        )
    needle = "buildSettings = {"
    if needle not in block:
        fail("XCBuildConfiguration 缺少 buildSettings")
    return block.replace(needle, f"{needle}\n\t\t\t\t{rendered}", 1)


def _existing_setting(block: str, key: str) -> str | None:
    match = re.search(
        rf"^\s*{re.escape(key)}\s*=\s*([^;]*);\s*$", block, re.MULTILINE
    )
    if not match:
        return None
    return match.group(1).strip().strip('"')


def _remove_line_containing(block: str, object_id: str) -> str:
    pattern = re.compile(rf"^[ \t]*{re.escape(object_id)}\b[^\n]*\n", re.MULTILINE)
    updated, count = pattern.subn("", block)
    if count > 1:
        fail(f"pbxproj 中 {object_id} 在 Runner target 内出现 {count} 次，拒绝猜测删除")
    return updated


def _remove_runner_widget_links(
    text: str, target_id: str, dependency_id: str, phase_id: str
) -> str:
    """解除主 App 对 Widget 的构建/嵌入；Widget target 本体保留以便恢复。"""
    marker = f"\t\t{target_id} /* Runner */ = {{"
    start = text.find(marker)
    if start < 0:
        fail(f"pbxproj 缺少 Runner native target：{target_id}")
    end = text.find("\n\t\t};", start)
    if end < 0:
        fail("Runner native target 块未正确结束")
    block = text[start:end]
    updated = _remove_line_containing(block, dependency_id)
    updated = _remove_line_containing(updated, phase_id)
    return text[:start] + updated + text[end:]


def _write_without_shared_groups(
    source: pathlib.Path, destination: pathlib.Path
) -> None:
    entitlements = load_plist(source)
    entitlements.pop(APP_GROUP_KEY, None)
    entitlements.pop(KEYCHAIN_GROUP_KEY, None)
    destination.write_bytes(plistlib.dumps(entitlements, fmt=plistlib.FMT_XML))


def _runner_target_block(text: str) -> tuple[int, int]:
    marker = f"\t\t{IOS_RUNNER_TARGET_ID} /* Runner */ = {{"
    start = text.find(marker)
    if start < 0:
        fail(f"pbxproj 缺少 Runner native target：{IOS_RUNNER_TARGET_ID}")
    end = text.find("\n\t\t};", start)
    if end < 0:
        fail("Runner native target 块未正确结束")
    return start, end


def _remove_embed_build_file_from_phase(
    text: str, phase_id: str, build_file_id: str
) -> str:
    marker = f"\t\t{phase_id} /* Embed App Extensions */ = {{"
    start = text.find(marker)
    if start < 0:
        return text
    end = text.find("\n\t\t};", start)
    if end < 0:
        fail("Embed App Extensions 阶段块未正确结束")
    block = text[start:end]
    updated = _remove_line_containing(block, build_file_id)
    return text[:start] + updated + text[end:]


def _embed_phase_is_empty(text: str, phase_id: str) -> bool:
    marker = f"\t\t{phase_id} /* Embed App Extensions */ = {{"
    start = text.find(marker)
    if start < 0:
        return True
    end = text.find("\n\t\t};", start)
    block = text[start:end]
    match = re.search(r"files = \(\n(.*?)\n\t\t\t\);", block, re.DOTALL)
    if not match:
        return True
    return not match.group(1).strip()


def _disable_ios_extension(text: str, dependency_id: str, build_file_id: str) -> str:
    """从 Runner 解除某个 iOS appex 的构建依赖与嵌入（可重复调用）。"""
    start, end = _runner_target_block(text)
    block = text[start:end]
    updated = _remove_line_containing(block, dependency_id)
    text = text[:start] + updated + text[end:]
    return _remove_embed_build_file_from_phase(
        text, IOS_EMBED_EXTENSIONS_PHASE_ID, build_file_id
    )


def _prune_ios_embed_phase_if_empty(text: str) -> str:
    if not _embed_phase_is_empty(text, IOS_EMBED_EXTENSIONS_PHASE_ID):
        return text
    start, end = _runner_target_block(text)
    block = text[start:end]
    updated = _remove_line_containing(block, IOS_EMBED_EXTENSIONS_PHASE_ID)
    return text[:start] + updated + text[end:]


def _disable_ios_widget_target(text: str) -> str:
    return _disable_ios_extension(
        text, IOS_WIDGET_DEPENDENCY_ID, IOS_WIDGET_EMBED_BUILD_FILE_ID
    )


def _disable_ios_keyboard_target(text: str) -> str:
    return _disable_ios_extension(
        text, IOS_KEYBOARD_DEPENDENCY_ID, IOS_KEYBOARD_EMBED_BUILD_FILE_ID
    )


def disable_macos_widget(args: argparse.Namespace) -> None:
    """只改 CI 检出副本：不构建/嵌入 appex，主 App 沿用原 entitlements 路径。"""
    path = pathlib.Path(args.project)
    text = path.read_text(encoding="utf-8")
    updated = _remove_runner_widget_links(
        text,
        MACOS_RUNNER_TARGET_ID,
        MACOS_WIDGET_DEPENDENCY_ID,
        MACOS_EMBED_EXTENSIONS_PHASE_ID,
    )
    path.write_text(updated, encoding="utf-8")
    entitlements = path.parent.parent / "Runner/Release.entitlements"
    _write_without_shared_groups(entitlements, entitlements)
    print("✅ macOS Widget 已从 CI 主 App 解除：不构建/嵌入 appex，共享组已移除")


def prepare_macos_release(args: argparse.Namespace) -> None:
    enabled = macos_widget_enabled()
    # 将布尔值规范化后写入 GITHUB_ENV，打包、重签和验收均消费同一结果。
    github_env(args.github_env, {"MACOS_WIDGET_ENABLED": "true" if enabled else "false"})
    if enabled:
        print("ℹ️ MACOS_WIDGET_ENABLED=true：保留 macOS Widget 构建与嵌入")
        return
    disable_macos_widget(args)


def configure_ios_project(args: argparse.Namespace) -> None:
    path = pathlib.Path(args.project)
    text = path.read_text(encoding="utf-8")
    identity = args.identity or os.environ.get("SIGNING_IDENTITY", "")
    if not identity:
        fail("缺少 codesign identity（--identity 或 SIGNING_IDENTITY）")

    widget_enabled = ios_widget_enabled()
    keyboard_enabled = ios_keyboard_enabled()
    shared_enabled = widget_enabled or keyboard_enabled
    main_entitlements = (
        "Runner/Runner.entitlements"
        if shared_enabled
        else IOS_WIDGET_DISABLED_ENTITLEMENTS
    )
    if not widget_enabled:
        text = _disable_ios_widget_target(text)
    if not keyboard_enabled:
        text = _disable_ios_keyboard_target(text)
    if not shared_enabled:
        text = _prune_ios_embed_phase_if_empty(text)
        ios_dir = path.parent.parent
        _write_without_shared_groups(
            ios_dir / "Runner/Runner.entitlements",
            ios_dir / IOS_WIDGET_DISABLED_ENTITLEMENTS,
        )

    keyboard_bundle_id = getattr(args, "keyboard_bundle_id", KEYBOARD_BUNDLE_ID)
    targets = {
        args.main_bundle_id: {
            "profile": args.main_profile,
            "entitlements": main_entitlements,
            "found": 0,
        },
    }
    if widget_enabled:
        targets[args.widget_bundle_id] = {
            "profile": args.widget_profile,
            "entitlements": "WidgetExtension/WidgetExtension.entitlements",
            "found": 0,
        }
    if keyboard_enabled:
        keyboard_profile = getattr(args, "keyboard_profile", "") or ""
        if not keyboard_profile:
            fail("IOS_KEYBOARD_ENABLED=true 但缺少 --keyboard-profile（键盘扩展 profile）")
        targets[keyboard_bundle_id] = {
            "profile": keyboard_profile,
            "entitlements": IOS_KEYBOARD_PROJECT_ENTITLEMENTS,
            "found": 0,
        }

    config_pattern = re.compile(
        r"(\t\t[A-Fa-f0-9]+ /\* Release \*/ = \{\n)(.*?)(\n\t\t\};)",
        re.DOTALL,
    )

    def replace_config(match: re.Match) -> str:
        header, block, footer = match.groups()
        bundle_id = _existing_setting(block, "PRODUCT_BUNDLE_IDENTIFIER")
        if bundle_id not in targets:
            return match.group(0)
        target = targets[bundle_id]
        target["found"] += 1

        actual_entitlements = _existing_setting(block, "CODE_SIGN_ENTITLEMENTS")
        allowed_entitlements = {target["entitlements"]}
        if bundle_id == args.main_bundle_id and not shared_enabled:
            # 首次从仓库正式 entitlements 迁移到 CI 去共享组副本；
            # 第二次（OTA）已是目标值，不接受其他未知文件。
            allowed_entitlements.add("Runner/Runner.entitlements")
        if actual_entitlements not in allowed_entitlements:
            fail(
                f"{bundle_id} 的 CODE_SIGN_ENTITLEMENTS 为 "
                f"{actual_entitlements!r}，拒绝用空文件或未知文件覆盖；"
                f"预期 {sorted(allowed_entitlements)}"
            )

        block = _set_scalar_setting(block, "CODE_SIGN_STYLE", "Manual")
        block = _set_scalar_setting(block, "CODE_SIGN_IDENTITY", identity)
        block = _set_scalar_setting(
            block, "CODE_SIGN_ENTITLEMENTS", target["entitlements"]
        )
        block = _set_scalar_setting(block, "DEVELOPMENT_TEAM", args.team_id)
        block = _set_scalar_setting(
            block, "PROVISIONING_PROFILE_SPECIFIER", target["profile"]
        )
        if args.disable_explicit_modules:
            block = _set_scalar_setting(block, "CLANG_ENABLE_EXPLICIT_MODULES", "NO")
            block = _set_scalar_setting(block, "SWIFT_ENABLE_EXPLICIT_MODULES", "NO")
        return header + block + footer

    updated = config_pattern.sub(replace_config, text)
    for bundle_id, target in targets.items():
        if target["found"] != 1:
            fail(
                f"Release 配置中应唯一找到 {bundle_id}，实际 {target['found']} 处；"
                "请重新核对 pbxproj 结构"
            )
    path.write_text(updated, encoding="utf-8")
    print(
        "✅ 已按 target 配置 iOS Release 手动签名："
        f"main={args.main_profile}, "
        f"widget={args.widget_profile if widget_enabled else 'disabled'}, "
        f"keyboard={targets[keyboard_bundle_id]['profile'] if keyboard_enabled else 'disabled'}；"
        f"主 App entitlements={main_entitlements}"
    )


def write_export_options(args: argparse.Namespace) -> None:
    output = pathlib.Path(args.output)
    widget_enabled = ios_widget_enabled()
    keyboard_enabled = ios_keyboard_enabled()
    profiles = {args.main_bundle_id: args.main_profile}
    scopes = ["主 App"]
    if widget_enabled:
        profiles[args.widget_bundle_id] = args.widget_profile
        scopes.append("Widget")
    if keyboard_enabled:
        keyboard_profile = getattr(args, "keyboard_profile", "") or ""
        if not keyboard_profile:
            fail("IOS_KEYBOARD_ENABLED=true 但缺少 --keyboard-profile（键盘扩展 profile）")
        keyboard_bundle_id = getattr(args, "keyboard_bundle_id", KEYBOARD_BUNDLE_ID)
        profiles[keyboard_bundle_id] = keyboard_profile
        scopes.append("键盘扩展")
    options = {
        "method": args.method,
        "teamID": args.team_id,
        "signingStyle": "manual",
        "provisioningProfiles": profiles,
        "stripSwiftSymbols": True,
        "uploadSymbols": True,
    }
    output.parent.mkdir(parents=True, exist_ok=True)
    with output.open("wb") as handle:
        plistlib.dump(options, handle, fmt=plistlib.FMT_XML, sort_keys=False)
    print(f"✅ ExportOptions 已写入 {output}，包含{'、'.join(scopes)}")


OTA_EXPORT_OLD = """      if (request.exportMethod != null) ...[
        '--export-method',
        request.exportMethod!,
      ],"""
OTA_EXPORT_NEW = """      // SlimeWorks：Flutter 自动生成的 ExportOptions 只覆盖主 App，
      // 这里无条件改用包含 Widget Bundle ID 的手动签名 plist。
      '--export-options-plist',
      p.join(project, '__EXPORT_OPTIONS__'),"""


def patch_ota_exporter(args: argparse.Namespace) -> None:
    """只修改 CI pub cache 中 flutter_patcher 的 iOS 导出参数。"""
    path = pathlib.Path(args.patcher_ios_dart)
    text = path.read_text(encoding="utf-8")
    replacement = OTA_EXPORT_NEW.replace("__EXPORT_OPTIONS__", args.export_options)
    if replacement in text and OTA_EXPORT_OLD not in text:
        print("✅ flutter_patcher 已使用双 Bundle ID ExportOptions（幂等）")
        return
    count = text.count(OTA_EXPORT_OLD)
    if count != 1:
        fail(
            f"{path}: 期望唯一 flutter_patcher export-method 代码块，实际 {count} 处；"
            "请重新评估 flutter_patcher 版本，不能静默跳过 OTA Widget 导出配置"
        )
    path.write_text(text.replace(OTA_EXPORT_OLD, replacement, 1), encoding="utf-8")
    print(f"✅ 已让 OTA 宿主构建使用 {args.export_options}（仅 CI pub cache）")


def check_source(args: argparse.Namespace) -> None:
    if args.platform == "ios":
        widget_enabled = ios_widget_enabled()
        keyboard_enabled = ios_keyboard_enabled()
        files = {
            "main": ROOT / "ios/Runner/Runner.entitlements",
        }
        if widget_enabled:
            files["widget"] = ROOT / "ios/WidgetExtension/WidgetExtension.entitlements"
        else:
            print("ℹ️ IOS_WIDGET_ENABLED=false：跳过 Widget entitlement 校验")
        if keyboard_enabled:
            files["keyboard"] = ROOT / IOS_KEYBOARD_SOURCE_ENTITLEMENTS
        else:
            print("ℹ️ IOS_KEYBOARD_ENABLED=false：跳过键盘扩展 entitlement 校验")
        shared_enabled = widget_enabled or keyboard_enabled
    else:
        shared_enabled = macos_widget_enabled()
        files = {
            "main": ROOT / "macos/Runner/Release.entitlements",
        }
        if shared_enabled:
            files["widget"] = ROOT / "macos/WidgetExtension/WidgetExtension.entitlements"
        else:
            print("ℹ️ MACOS_WIDGET_ENABLED=false：跳过共享 App Group/Keychain 源校验")
    expected_group = EXPECTED_GROUPS[args.platform]
    for role, path in files.items():
        entitlements = load_plist(path)
        if not shared_enabled:
            print(f"ℹ️ 无共享扩展模式不要求共享组：{role} {path.relative_to(ROOT)}")
            continue
        groups = entitlements.get(APP_GROUP_KEY) or []
        if expected_group not in groups:
            fail(f"{path} 缺少 App Group {expected_group}: {groups}")
        keychain_groups = entitlements.get(KEYCHAIN_GROUP_KEY) or []
        expected_keychain = (
            IOS_SOURCE_KEYCHAIN_GROUP
            if args.platform == "ios"
            else EXPECTED_KEYCHAIN_GROUP
        )
        if expected_keychain not in keychain_groups:
            fail(f"{path} 缺少 Keychain group {expected_keychain}: {keychain_groups}")
        print(f"✅ 源 entitlement（尚未签名）正确：{role} {path.relative_to(ROOT)}")


class Bundle:
    def __init__(self, path: pathlib.Path, role: str):
        self.path = path
        self.role = role
        mac_info = path / "Contents/Info.plist"
        if mac_info.is_file():
            self.info_path = mac_info
            self.executable_dir = path / "Contents/MacOS"
        else:
            self.info_path = path / "Info.plist"
            self.executable_dir = path
        self.info = load_plist(self.info_path)

    @property
    def bundle_id(self) -> str:
        return str(self.info.get("CFBundleIdentifier", ""))

    @property
    def executable(self) -> pathlib.Path:
        name = self.info.get("CFBundleExecutable")
        if not isinstance(name, str) or not name:
            fail(f"{self.role} 缺少 CFBundleExecutable：{self.info_path}")
        executable = self.executable_dir / name
        if not executable.is_file():
            fail(f"{self.role} 可执行文件不存在：{executable}")
        return executable

    def architectures(self) -> set[str]:
        result = run(["lipo", "-archs", self.executable])
        if isinstance(result.stdout, bytes):
            output = result.stdout.decode("utf-8", "replace")
        else:
            output = result.stdout
        return set(output.split())


def _find_widget(main_app: Bundle, platform: str) -> Bundle:
    plugins = (
        main_app.path / "Contents/PlugIns"
        if platform == "macos"
        else main_app.path / "PlugIns"
    )
    candidates: list[Bundle] = []
    if plugins.is_dir():
        for path in sorted(plugins.glob("*.appex")):
            bundle = Bundle(path, "widget-candidate")
            if bundle.bundle_id == WIDGET_BUNDLE_ID:
                candidates.append(bundle)
    if len(candidates) != 1:
        found = [p.name for p in plugins.glob("*.appex")] if plugins.is_dir() else []
        fail(
            f"期望唯一 {WIDGET_BUNDLE_ID} appex 位于 {plugins}，"
            f"实际匹配 {len(candidates)} 个；PlugIns={found}"
        )
    widget = candidates[0]
    widget.role = "widget"
    return widget


def _find_keyboard(main_app: Bundle) -> Bundle:
    plugins = main_app.path / "PlugIns"
    candidates: list[Bundle] = []
    if plugins.is_dir():
        for path in sorted(plugins.glob("*.appex")):
            bundle = Bundle(path, "keyboard-candidate")
            if bundle.bundle_id == KEYBOARD_BUNDLE_ID:
                candidates.append(bundle)
    if len(candidates) != 1:
        found = [p.name for p in plugins.glob("*.appex")] if plugins.is_dir() else []
        fail(
            f"期望唯一 {KEYBOARD_BUNDLE_ID} appex 位于 {plugins}，"
            f"实际匹配 {len(candidates)} 个；PlugIns={found}"
        )
    keyboard = candidates[0]
    keyboard.role = "keyboard"
    return keyboard


def _check_info(
    main: Bundle,
    widget: Bundle | None,
    keyboard: Bundle | None,
    platform: str,
    require_arm64: bool,
    *,
    widget_enabled: bool = True,
    keyboard_enabled: bool = False,
) -> None:
    if main.bundle_id != MAIN_BUNDLE_ID:
        fail(f"主 App Bundle ID 错误：{main.bundle_id!r} != {MAIN_BUNDLE_ID!r}")
    if widget is None and widget_enabled:
        fail("Widget 校验启用时缺少 appex")
    if widget is not None and widget.bundle_id != WIDGET_BUNDLE_ID:
        fail(f"Widget Bundle ID 错误：{widget.bundle_id!r}")
    if keyboard is None and keyboard_enabled:
        fail("键盘扩展校验启用时缺少 appex")
    if keyboard is not None and keyboard.bundle_id != KEYBOARD_BUNDLE_ID:
        fail(f"键盘扩展 Bundle ID 错误：{keyboard.bundle_id!r}")

    expected_group = EXPECTED_GROUPS[platform] if widget is not None else None
    bundles = [main]
    if widget is not None:
        bundles.append(widget)
    if keyboard is not None:
        bundles.append(keyboard)
    for bundle in bundles:
        if not bundle.info.get("CFBundleShortVersionString"):
            fail(f"{bundle.role} 缺少 CFBundleShortVersionString")
        if not bundle.info.get("CFBundleVersion"):
            fail(f"{bundle.role} 缺少 CFBundleVersion")
        if widget is not None and bundle is not keyboard:
            if bundle.info.get("WidgetAppGroup") != expected_group:
                fail(
                    f"{bundle.role} Info.plist 的 WidgetAppGroup 不是 {expected_group}: "
                    f"{bundle.info.get('WidgetAppGroup')!r}"
                )
            if bundle.info.get("WidgetKeychainAccessGroup") != EXPECTED_KEYCHAIN_GROUP:
                fail(
                    f"{bundle.role} Info.plist 的 WidgetKeychainAccessGroup 不是 "
                    f"{EXPECTED_KEYCHAIN_GROUP}"
                )
        print(
            f"✅ Info：{bundle.role}={bundle.bundle_id}, "
            f"version={bundle.info.get('CFBundleShortVersionString')} "
            f"({bundle.info.get('CFBundleVersion')})"
        )

    main_arches = main.architectures()
    if not main_arches:
        fail("无法读取主 App 架构")
    extension_arches: list[str] = []
    for extension, role, point_id in (
        (widget, "Widget", WIDGET_POINT_ID),
        (keyboard, "键盘扩展", KEYBOARD_POINT_ID),
    ):
        if extension is None:
            continue
        extension_info = extension.info.get("NSExtension")
        if not isinstance(extension_info, dict):
            fail(f"{role} Info.plist 缺少 NSExtension")
        if extension_info.get("NSExtensionPointIdentifier") != point_id:
            fail(
                f"{role} NSExtensionPointIdentifier 错误："
                f"{extension_info.get('NSExtensionPointIdentifier')!r}"
            )
        if role == "键盘扩展":
            attrs = extension_info.get("NSExtensionAttributes")
            if not isinstance(attrs, dict):
                fail("键盘扩展 NSExtensionAttributes 缺失")
            if attrs.get("PrimaryLanguage") != "zh-Hans":
                fail(
                    "键盘扩展 PrimaryLanguage 应为 zh-Hans："
                    f"{attrs.get('PrimaryLanguage')!r}"
                )
            if attrs.get("RequestsOpenAccess") is not True:
                fail("键盘扩展 RequestsOpenAccess 应为 true（申请允许完全访问，由用户在系统设置开启）")
            principal = extension_info.get("NSExtensionPrincipalClass")
            if not isinstance(principal, str) or not principal.endswith(
                ".KeyboardViewController"
            ):
                fail(f"键盘扩展 NSExtensionPrincipalClass 异常：{principal!r}")
        if main.info["CFBundleVersion"] != extension.info["CFBundleVersion"]:
            fail(f"主 App 与 {role} 的 CFBundleVersion 不一致")
        if main.info["CFBundleShortVersionString"] != extension.info[
            "CFBundleShortVersionString"
        ]:
            fail(f"主 App 与 {role} 的 CFBundleShortVersionString 不一致")
        arches = extension.architectures()
        if not arches:
            fail(f"无法读取 {role} 架构")
        if platform == "macos":
            missing = main_arches - arches
            if missing:
                fail(f"{role} 缺少主 App 的架构切片：{sorted(missing)}")
        if require_arm64 and "arm64" not in arches:
            fail(f"正式 iOS 设备包的 {role} 缺少 arm64：{sorted(arches)}")
        extension_arches.append(f"{role.lower()}={sorted(arches)}")

    if require_arm64 and "arm64" not in main_arches:
        fail(f"正式 iOS 设备包的 main 缺少 arm64：{sorted(main_arches)}")
    suffix = ("".join(", " + item for item in extension_arches))
    print(f"✅ 架构：main={sorted(main_arches)}{suffix}")


def _codesign_entitlements(bundle: Bundle) -> dict:
    result = run(
        [
            "codesign",
            "-d",
            "--entitlements",
            ":-",
            "--xml",
            bundle.path,
        ]
    )
    try:
        entitlements = plistlib.loads(result.stdout)
    except plistlib.InvalidFileException as exc:
        fail(f"{bundle.role} 没有可解析的已签名 entitlement：{exc}")
    if not isinstance(entitlements, dict) or not entitlements:
        fail(f"{bundle.role} 的签名 entitlement 为空")
    return entitlements


def _check_signed_entitlements(
    main: Bundle,
    widget: Bundle | None,
    keyboard: Bundle | None,
    expected_group: str,
) -> None:
    main_entitlements = _codesign_entitlements(main)
    extensions = [bundle for bundle in (widget, keyboard) if bundle is not None]
    if not extensions:
        groups = set(main_entitlements.get(APP_GROUP_KEY) or [])
        keychain_groups = set(main_entitlements.get(KEYCHAIN_GROUP_KEY) or [])
        unexpected = groups & set(EXPECTED_GROUPS.values())
        if unexpected or EXPECTED_KEYCHAIN_GROUP in keychain_groups:
            fail(
                "无扩展包的主 App 仍含共享组 entitlement："
                f"groups={sorted(groups)}, keychain={sorted(keychain_groups)}"
            )
        print("✅ 已签名 entitlement：无扩展共享组")
        return

    for bundle in [main, *extensions]:
        entitlements = main_entitlements if bundle is main else _codesign_entitlements(bundle)
        groups = set(entitlements.get(APP_GROUP_KEY) or [])
        if expected_group not in groups:
            fail(
                f"{bundle.role} 签名缺少 App Group {expected_group}："
                f"actual={sorted(groups)}"
            )
        keychain_groups = set(entitlements.get(KEYCHAIN_GROUP_KEY) or [])
        if EXPECTED_KEYCHAIN_GROUP not in keychain_groups:
            fail(
                f"{bundle.role} 签名缺少 Keychain group "
                f"{EXPECTED_KEYCHAIN_GROUP}：actual={sorted(keychain_groups)}"
            )
    roles = "、".join(bundle.role for bundle in extensions)
    print(
        f"✅ 已签名 entitlement：AppGroup={expected_group}, "
        f"KeychainGroup={EXPECTED_KEYCHAIN_GROUP}（{roles}）"
    )


def _verify_codesign(bundle: Bundle, *, deep: bool) -> None:
    args = ["codesign", "--verify", "--strict", "--verbose=2"]
    if deep:
        args.append("--deep")
    args.append(bundle.path)
    run(args)
    print(f"✅ codesign verify：{bundle.role}")


def _verify_embedded_ios_profile(bundle: Bundle, expected_group: str) -> None:
    path = bundle.path / "embedded.mobileprovision"
    if not path.is_file():
        fail(f"{bundle.role} 缺少 embedded.mobileprovision：{path}")
    profile = decode_profile(path)
    validate_profile(
        profile,
        role=bundle.role,
        team_id=DEFAULT_TEAM_ID,
        bundle_id=bundle.bundle_id,
        expected_group=expected_group,
    )


def _verify_embedded_macos_profiles(main: Bundle, widget: Bundle) -> None:
    """自签 Mac App 使用受限共享组时，必须携带匹配的 macOS profile。"""
    expected_group = EXPECTED_GROUPS["macos"]
    for bundle in (main, widget):
        path = bundle.path / "Contents/embedded.provisionprofile"
        if not path.is_file():
            fail(
                f"{bundle.role} 缺少 {path}；App Group/Keychain 受限权限"
                "无法在无 profile 的自签包上通过 AMFI 校验"
            )
        profile = decode_profile(path)
        validate_profile(
            profile,
            role=bundle.role,
            team_id=DEFAULT_TEAM_ID,
            bundle_id=bundle.bundle_id,
            expected_group=expected_group,
        )


def verify_bundle(main_app: Bundle, args: argparse.Namespace) -> None:
    if args.platform == "ios":
        widget_enabled = ios_widget_enabled()
        keyboard_enabled = ios_keyboard_enabled()
        plugins = main_app.path / "PlugIns"
        switch_name = "IOS_WIDGET_ENABLED"
    else:
        widget_enabled = macos_widget_enabled()
        keyboard_enabled = False
        plugins = main_app.path / "Contents/PlugIns"
        switch_name = "MACOS_WIDGET_ENABLED"

    allowed_ids = set()
    if widget_enabled:
        allowed_ids.add(WIDGET_BUNDLE_ID)
    if keyboard_enabled:
        allowed_ids.add(KEYBOARD_BUNDLE_ID)
    if plugins.is_dir():
        for path in sorted(plugins.glob("*.appex")):
            bundle = Bundle(path, "extension")
            if bundle.bundle_id not in allowed_ids:
                fail(
                    f"{switch_name} 配置下不应存在的 appex：{path.name} "
                    f"({bundle.bundle_id})"
                )

    widget = _find_widget(main_app, args.platform) if widget_enabled else None
    keyboard = _find_keyboard(main_app) if keyboard_enabled else None
    _check_info(
        main_app,
        widget,
        keyboard,
        args.platform,
        args.require_arm64,
        widget_enabled=widget_enabled,
        keyboard_enabled=keyboard_enabled,
    )

    if args.mode == "static":
        print(
            "STATIC PASS：仅验证嵌入、Bundle ID、Info.plist、版本与架构；"
            "codesign、实际 entitlements 和 provisioning profile 均未验证。"
        )
        return

    extensions = [bundle for bundle in (widget, keyboard) if bundle is not None]
    for bundle in extensions:
        _verify_codesign(bundle, deep=False)
    _verify_codesign(main_app, deep=True)
    expected_group = EXPECTED_GROUPS[args.platform]
    _check_signed_entitlements(main_app, widget, keyboard, expected_group)

    if args.platform == "ios":
        bundles = [main_app, *extensions]
        for bundle in bundles:
            _verify_embedded_ios_profile(
                bundle, expected_group if extensions else ""
            )
    elif widget is not None:
        _verify_embedded_macos_profiles(main_app, widget)
    print("SIGNED PASS：签名、实际 entitlement、App Group/Keychain 均通过。")


def _find_main_app(root: pathlib.Path) -> Bundle:
    candidates = sorted(root.glob("Payload/*.app"))
    if len(candidates) != 1:
        fail(f"IPA 中应唯一存在 Payload/*.app，实际 {len(candidates)} 个")
    return Bundle(candidates[0], "main")


def _attach_dmg(dmg: pathlib.Path, mount: pathlib.Path) -> None:
    """挂载 DMG 校验；刚 create/codesign 完的镜像偶发 attach 返回
    `Resource temporarily unavailable`，短暂退避重试后再判定失败。"""
    attempts = 5
    for attempt in range(1, attempts + 1):
        result = run(
            [
                "hdiutil",
                "attach",
                dmg,
                "-nobrowse",
                "-readonly",
                "-mountpoint",
                mount,
            ],
            check=False,
        )
        if result.returncode == 0:
            return
        detail = (result.stderr or "").strip()[-1200:]
        if attempt < attempts:
            print(
                f"⚠️ hdiutil attach 失败（第 {attempt}/{attempts} 次），稍后重试：{detail}",
                file=sys.stderr,
            )
            time.sleep(2)
            continue
        fail(f"命令失败 ({result.returncode}): hdiutil attach {dmg}\n{detail}")


def verify_app(args: argparse.Namespace) -> None:
    if bool(args.app) + bool(args.ipa) + bool(args.dmg) != 1:
        fail("verify-app 必须且只能指定 --app、--ipa、--dmg 之一")

    if args.app:
        verify_bundle(Bundle(pathlib.Path(args.app), "main"), args)
        return

    with tempfile.TemporaryDirectory(prefix="widget-verify-") as temp_name:
        temp = pathlib.Path(temp_name)
        if args.ipa:
            with zipfile.ZipFile(args.ipa) as archive:
                for info in archive.infolist():
                    target = (temp / info.filename).resolve()
                    if temp.resolve() not in target.parents and target != temp.resolve():
                        fail(f"IPA 含越界路径：{info.filename}")
                archive.extractall(temp)
            verify_bundle(_find_main_app(temp), args)
            return

        mount = temp / "dmg"
        mount.mkdir()
        attached = False
        try:
            _attach_dmg(pathlib.Path(args.dmg), mount)
            attached = True
            apps = sorted(mount.glob("*.app"))
            if len(apps) != 1:
                fail(f"DMG 根目录应唯一包含 .app，实际 {len(apps)} 个")
            verify_bundle(Bundle(apps[0], "main"), args)
        finally:
            if attached:
                subprocess.run(
                    ["hdiutil", "detach", mount, "-quiet"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    check=False,
                )


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    install = sub.add_parser("install-profiles")
    install.add_argument("--main-env", default="IOS_PROVISIONING_PROFILE")
    install.add_argument("--widget-env", default="IOS_WIDGET_PROVISIONING_PROFILE")
    install.add_argument("--keyboard-env", default="IOS_KEYBOARD_PROVISIONING_PROFILE")
    install.add_argument("--team-id", default="")
    install.add_argument("--main-bundle-id", default=MAIN_BUNDLE_ID)
    install.add_argument("--widget-bundle-id", default=WIDGET_BUNDLE_ID)
    install.add_argument("--keyboard-bundle-id", default=KEYBOARD_BUNDLE_ID)
    install.add_argument("--github-env", default="")
    install.add_argument("--work-dir", default="")
    install.set_defaults(func=install_profiles)

    prepare_macos = sub.add_parser("prepare-macos-release")
    prepare_macos.add_argument("--project", required=True)
    prepare_macos.add_argument("--github-env", default="")
    prepare_macos.set_defaults(func=prepare_macos_release)

    configure = sub.add_parser("configure-ios-project")
    configure.add_argument("--project", required=True)
    configure.add_argument("--main-profile", required=True)
    configure.add_argument("--widget-profile", required=True)
    configure.add_argument("--keyboard-profile", default="")
    configure.add_argument("--identity", default="")
    configure.add_argument("--team-id", default=DEFAULT_TEAM_ID)
    configure.add_argument("--main-bundle-id", default=MAIN_BUNDLE_ID)
    configure.add_argument("--widget-bundle-id", default=WIDGET_BUNDLE_ID)
    configure.add_argument("--keyboard-bundle-id", default=KEYBOARD_BUNDLE_ID)
    configure.add_argument("--disable-explicit-modules", action="store_true")
    configure.set_defaults(func=configure_ios_project)

    export = sub.add_parser("write-export-options")
    export.add_argument("--output", required=True)
    export.add_argument("--main-profile", required=True)
    export.add_argument("--widget-profile", required=True)
    export.add_argument("--keyboard-profile", default="")
    export.add_argument("--team-id", default=DEFAULT_TEAM_ID)
    export.add_argument("--main-bundle-id", default=MAIN_BUNDLE_ID)
    export.add_argument("--widget-bundle-id", default=WIDGET_BUNDLE_ID)
    export.add_argument("--keyboard-bundle-id", default=KEYBOARD_BUNDLE_ID)
    export.add_argument("--method", default="release-testing")
    export.set_defaults(func=write_export_options)

    source = sub.add_parser("check-source")
    source.add_argument("--platform", choices=["ios", "macos"], required=True)
    source.set_defaults(func=check_source)

    verify = sub.add_parser("verify-app")
    verify.add_argument("--platform", choices=["ios", "macos"], required=True)
    verify.add_argument("--mode", choices=["static", "signed"], required=True)
    verify.add_argument("--app")
    verify.add_argument("--ipa")
    verify.add_argument("--dmg")
    verify.add_argument(
        "--require-arm64",
        action="store_true",
        help="正式 iOS 设备包要求主 App、Widget 与键盘扩展都含 arm64",
    )
    verify.set_defaults(func=verify_app)

    ota_export = sub.add_parser("patch-ota-exporter")
    ota_export.add_argument("--patcher-ios-dart", required=True)
    ota_export.add_argument("--export-options", default="ios/ExportOptions.plist")
    ota_export.set_defaults(func=patch_ota_exporter)
    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    try:
        if args.command == "install-profiles" and not args.work_dir:
            args.work_dir = tempfile.mkdtemp(prefix="widget-profiles-")
        args.func(args)
        return 0
    except ValidationError as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1
    except (OSError, subprocess.SubprocessError, zipfile.BadZipFile) as exc:
        print(f"❌ {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
