#!/usr/bin/env python3
"""PRD 中可纯逻辑验证的共享语义参考实现。

这些函数是测试侧的“可执行契约”，用于在没有业务代码时先锁定：
节省率公式、5% 严格边界、五种源文件策略的删除/改名条件、有效总数分母。
产品实现落地后，Rust 单元测试应覆盖同一组边界，不能只让本文件自测。
"""

from __future__ import annotations

from typing import Iterable

POLICIES = ("keep", "delete", "confirm", "over5", "trash")

TERMINAL_STATUSES = {"completed", "skipped", "failed", "cancelled", "needs_attention"}

# PRD 状态机中的非终态；用于恢复和“有效总数”计算。
ACTIVE_STATUSES = {
    "discovered",
    "probing",
    "fingerprinting",
    "queued",
    "starting",
    "running",
    "verifying",
    "finalizing",
    "deleting_source",
    "restoring_name",
    "pending_delete_confirmation",
}


def savings_pct(source_size: int, output_size: int) -> float:
    """统一节省率公式；源体积为 0 时返回 0，避免除零假成功。"""
    if source_size <= 0:
        return 0.0
    return (source_size - output_size) / source_size * 100.0


def is_no_benefit(source_size: int, output_size: int) -> bool:
    """成品不小于源文件即无收益，必须保留源文件。"""
    return output_size >= source_size


def delete_decision(
    policy: str,
    source_size: int,
    output_size: int,
    *,
    verified: bool,
    source_identity_matches: bool = True,
    container_preserved: bool = True,
    trash_available: bool = True,
) -> dict[str, object]:
    """按 PRD 3.2 返回是否删除/移入回收站、是否需要待确认、是否恢复原名。

    任何策略下，未校验、源身份不一致、输出变大或容器/轨道无法安全保留时
    都不得删除源文件；回收站不可用时也不得降级为永久删除。
    """
    if policy not in POLICIES:
        raise ValueError(f"未知源文件策略：{policy}")
    base = {
        "policy": policy,
        "delete": False,
        "trash": False,
        "pending_confirmation": False,
        "restore_name": False,
        "reason": "",
    }
    if not verified:
        base["reason"] = "成品未通过校验"
        return base
    if not source_identity_matches:
        base["reason"] = "源文件身份不一致"
        return base
    if not container_preserved:
        base["reason"] = "无法保持源容器/扩展名"
        return base
    if is_no_benefit(source_size, output_size):
        base["reason"] = "压缩无收益，保留源文件"
        return base

    if policy == "keep":
        base["reason"] = "策略为不删除"
        return base
    if policy == "confirm":
        base["pending_confirmation"] = True
        base["reason"] = "等待批次结束后的全量二次确认"
        return base
    if policy == "over5":
        if savings_pct(source_size, output_size) > 5.0:
            base.update({"delete": True, "restore_name": True, "reason": "节省率严格大于 5%"})
        else:
            base["reason"] = "未达到严格大于 5% 的删除阈值"
        return base
    if policy == "trash":
        if not trash_available:
            base["reason"] = "回收站不可用，保留源文件"
            return base
        base.update({"trash": True, "restore_name": True, "reason": "成品校验通过，移入回收站"})
        return base
    base.update({"delete": True, "restore_name": True, "reason": "成品校验通过且严格变小"})
    return base


def effective_total(statuses: Iterable[str]) -> dict[str, int]:
    """取消任务从分母移除；已处理只统计终态，避免取消后 N/N 卡死。"""
    items = list(statuses)
    effective = [status for status in items if status != "cancelled"]
    processed = [status for status in effective if status in TERMINAL_STATUSES]
    active = [status for status in effective if status in ACTIVE_STATUSES]
    return {
        "total": len(items),
        "effective": len(effective),
        "processed": len(processed),
        "active": len(active),
        "cancelled": len(items) - len(effective),
    }
