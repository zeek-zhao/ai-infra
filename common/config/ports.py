#!/usr/bin/env python3
# common/config/ports.py —— ports.yaml 端口唯一真源（python 权威单实现，Q10）
#
# 契约：contracts/config.yaml（config@1.0.0，待需求方确认）；错误码：CFG-001
# （errors.yaml，需求方提案登记）。语义层复用 common/core 事件设施
# （emit_event/fail/exit_of_code/source_of_code），不重复实现。
# CLI：ports.py <function> <args...>；退出码 = 函数返回码（errors.yaml 语义）。
# stdout 只出数据：KEY=VALUE 统计与冲突矩阵行；日志与事件走 stderr。
#
# schema（contracts/config.yaml settings）：schema_version 必填；条目必填
# solution/service/port/protocol/published/loopback（note 可选）；
# port 为 1-65535 整数；protocol ∈ tcp/udp；published/loopback 为布尔。
# 字段机器可读——「默认不发布」等语义走 published 字段（修缺陷 #2）。

import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "core"))
import core  # noqa: E402  —— 复用核心层设施

try:
    import yaml
except ImportError:  # pragma: no cover
    print("缺少 PyYAML（python3-yaml）", file=sys.stderr)
    sys.exit(1)

REQUIRED_FIELDS = ("solution", "service", "port", "protocol", "published", "loopback")
# schema v2（需求 v2.0.0 D29）：host_port=宿主发布端口；host null=不经宿主（gateway 反代/隧道 0 映射）
# published: true 时 host_port 必为 1-65535 整数（校验器强制）
OPTIONAL_INT_FIELDS = ("host_port",)
PROTOCOLS = ("tcp", "udp")
SCHEMA_VERSION = 2

SRC = "core.config"


# ── 解析与 schema 校验 ────────────────────────────────────────────
def load_doc(path):
    """解析 + schema 校验。返回 (doc, violations)；violations 空 = 通过。"""
    violations = []
    if not path or not os.path.isfile(path):
        violations.append({"type": "schema_file", "detail": "文件不存在: %s" % path})
        return None, violations
    try:
        with open(path, encoding="utf-8") as fh:
            doc = yaml.safe_load(fh)
    except yaml.YAMLError as exc:
        violations.append({"type": "schema_yaml", "detail": "YAML 解析失败: %s" % exc})
        return None, violations
    if not isinstance(doc, dict):
        violations.append({"type": "schema_top", "detail": "顶层必须为映射"})
        return None, violations
    sv = doc.get("schema_version")
    if sv is None:
        violations.append({"type": "schema_version", "detail": "缺少 schema_version（机器可读必填）"})
    elif sv != SCHEMA_VERSION:
        violations.append({"type": "schema_version", "detail": "schema_version 不受支持: %r" % (sv,)})
    ports = doc.get("ports")
    if not isinstance(ports, list) or not ports:
        violations.append({"type": "schema_ports", "detail": "缺少非空 ports 列表"})
        return doc, violations
    for i, entry in enumerate(ports, 1):
        if not isinstance(entry, dict):
            violations.append({"type": "schema_entry", "detail": "第 %d 条目非映射" % i})
            continue
        for field in REQUIRED_FIELDS:
            if entry.get(field) is None:
                violations.append({"type": "field_missing", "detail": "第 %d 条目缺 %s" % (i, field)})
        port = entry.get("port")
        if port is not None and not isinstance(port, bool):
            if not isinstance(port, int):
                violations.append({"type": "field_type", "detail": "第 %d 条目 port 非整数: %r" % (i, port)})
            elif not 1 <= port <= 65535:
                violations.append({"type": "field_type", "detail": "第 %d 条目 port 越界: %r" % (i, port)})
        proto = entry.get("protocol")
        if proto is not None and proto not in PROTOCOLS:
            violations.append({"type": "field_type", "detail": "第 %d 条目 protocol 非法: %r" % (i, proto)})
        for flag in ("published", "loopback"):
            flag_v = entry.get(flag)
            if flag_v is not None and not isinstance(flag_v, bool):
                violations.append({"type": "field_type", "detail": "第 %d 条目 %s 非布尔: %r" % (i, flag, flag_v)})
        for field in OPTIONAL_INT_FIELDS:
            hv = entry.get(field)
            if hv is None:
                continue
            if isinstance(hv, bool) or not isinstance(hv, int):
                violations.append({"type": "field_type", "detail": "第 %d 条目 %s 非整数: %r" % (i, field, hv)})
            elif not 1 <= hv <= 65535:
                violations.append({"type": "field_type", "detail": "第 %d 条目 %s 越界: %r" % (i, field, hv)})
        if entry.get("published") is True and entry.get("host_port") is None:
            violations.append({"type": "field_missing", "detail": "第 %d 条目 published=true 缺 host_port（schema v2 强制）" % i})
    return doc, violations


def _stats(doc):
    """统计 entries 与 published（schema 通过时 doc 必含 ports）。"""
    ports = (doc or {}).get("ports") or []
    published = sum(1 for e in ports if isinstance(e, dict) and e.get("published") is True)
    return len(ports), published


# ── cfg_ports_load ────────────────────────────────────────────────
def cfg_ports_load(argv):
    if not argv:
        core.fail("CFG-001", "缺少 ports.yaml 路径")
        return core.exit_of_code("CFG-001")
    path = argv[0]
    doc, violations = load_doc(path)
    if violations:
        for v in violations:
            core.emit_event("ERROR", SRC, "CFG-001", "schema: %(type)s %(detail)s" % v)
        core.fail("CFG-001", "配置 schema 校验失败: %d 处（明细见事件流）" % len(violations))
        return core.exit_of_code("CFG-001")
    entries, published = _stats(doc)
    print("schema_version=%s" % doc["schema_version"])
    print("entries=%d" % entries)
    print("published=%d" % published)
    core.emit_event("INFO", SRC, "-", "端口真源已加载: %s（%d 条）" % (path, entries))
    return 0


# ── cfg_ports_conflicts ───────────────────────────────────────────
def cfg_ports_conflicts(argv):
    if not argv:
        core.fail("CFG-001", "缺少 ports.yaml 路径")
        return core.exit_of_code("CFG-001")
    path = argv[0]
    doc, violations = load_doc(path)
    rows = []
    if violations:
        # schema 违规清单进矩阵（CI 门禁一眼看到缺哪些字段）
        for v in violations:
            rows.append(("schema", "-", "%(type)s %(detail)s" % v))
    else:
        ports = doc["ports"]
        by_port = {}
        for entry in ports:
            by_port.setdefault(entry["port"], []).append(entry)
        for port in sorted(by_port):
            group = by_port[port]
            if len(group) > 1:
                # 运行冲突判定（schema v2）：同方案栈（共享 netns）或任一 published
                # （宿主端口域）才算冲突；跨方案栈 host null 容器端口不计（netns 隔离，
                # 例：gateway homepage 3000 与 devbox-ssh dev 3000——需求 v2.0.0 有意并存）
                same_stack = len(set(g.get("solution") for g in group)) < len(group)
                any_pub = any(g.get("published") is True for g in group)
                if same_stack or any_pub:
                    names = "|".join("%s/%s" % (g["solution"], g["service"]) for g in group)
                    rows.append(("duplicate_port", str(port), names))
            pub = [g for g in group if g.get("published") is True]
            if len(pub) > 1:
                names = "|".join("%s/%s" % (g["solution"], g["service"]) for g in pub)
                rows.append(("published_duplicate", str(port), names))
        for entry in ports:
            if entry.get("loopback") is True and entry.get("published") is True:
                rows.append((
                    "loopback_published",
                    str(entry["port"]),
                    "%s/%s" % (entry["solution"], entry["service"]),
                ))
    entries, published = _stats(doc)
    print("entries=%d" % entries)
    print("published=%d" % published)
    print("conflicts=%d" % len(rows))
    for rtype, port, detail in rows:
        print("conflict=%s port=%s detail=%s" % (rtype, port, detail))
    if rows:
        core.emit_event("ERROR", SRC, "-", "冲突矩阵: %d 处（明细见 stdout）" % len(rows))
        return 1
    core.emit_event("INFO", SRC, "-", "无冲突: %d 条目" % entries)
    return 0


# ── 分发 ─────────────────────────────────────────────────────────
FUNCTIONS = {
    "cfg_ports_load": cfg_ports_load,
    "cfg_ports_conflicts": cfg_ports_conflicts,
}


def main() -> int:
    if len(sys.argv) < 2:
        print("用法: ports.py <function> [args...]", file=sys.stderr)
        return 1
    os.environ["CORE_CALL_START_MS"] = str(core.now_ms())
    core.state_ready()
    func = sys.argv[1]
    handler = FUNCTIONS.get(func)
    if handler is None:
        print("未知函数: %s" % func, file=sys.stderr)
        return 127
    return handler(sys.argv[2:]) or 0


if __name__ == "__main__":
    sys.exit(main())
