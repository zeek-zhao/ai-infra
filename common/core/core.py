#!/usr/bin/env python3
# common/core/core.py —— 核心层 Python 镜像实现
#
# 契约：contracts/core.yaml（core@1.0.0）；错误码：contracts/errors.yaml。
# 与 core.sh 行为逐一相同（镜像实现）：同一状态协议、同一事件行格式、
# 同一信封键集、同一数据输出键、同一错误码与退出码。
# python_min 3.10；核心层零第三方依赖。
#
# CLI：python3 core.py <function> [args...] [--json]
# 退出码 = 函数返回码（errors.yaml 语义）。

import datetime
import io
import os
import pwd
import re
import shutil
import socket
import subprocess
import sys
import time

CORE_CONTRACT_VERSION = "core@1.0.0"

STATE = os.environ.get("CORE_STATE_DIR") or os.path.join(
    os.environ.get("TMPDIR", "/tmp"), "ai-infra-core"
)

CORE_JSON_MODE = False


# ── 基础设施 ──────────────────────────────────────────────────────
def now_iso() -> str:
    return datetime.datetime.now().astimezone().isoformat(timespec="seconds")


def now_ms() -> int:
    return int(time.time() * 1000)


def rand4() -> str:
    return os.urandom(2).hex()[:4]


def state_ready() -> None:
    os.makedirs(STATE, exist_ok=True)
    for name in ("events.log", "captures.tsv", "ranges.tsv"):
        path = os.path.join(STATE, name)
        if not os.path.exists(path):
            with open(path, "a", encoding="utf-8"):
                pass


def exit_of_code(code: str) -> int:
    # 与 contracts/errors.yaml 各码 exit 同步（本层码多为 1；CONF-001=64、CORE-LOCK-001=6、DEPLOY-USR-001=130）
    if code == "CONF-001":
        return 64
    if code == "CORE-LOCK-001":
        return 6
    if code == "DEPLOY-USR-001":
        return 130
    return 1


def source_of_code(code: str) -> str:
    prefixes = [
        ("CORE-EVT-", "core.evt"),
        ("CORE-REP-", "core.report"),
        ("CORE-FS-", "core.fs"),
        ("CORE-AUTH-", "core.auth"),
        ("CORE-UTIL-", "core.util"),
        ("CORE-TIME-", "core.time"),
        ("CORE-VER-", "core.version"),
        ("CORE-LOCK-", "core.lock"),
        ("CORE-ENV-", "core.env"),
        ("CORE-NET-", "core.net"),
        ("CONF-", "core.confirm"),
        ("DK-", "core.docker"),
        ("DEPLOY-", "deploy.preflight"),
    ]
    for prefix, source in prefixes:
        if code.startswith(prefix):
            return source
    return "core"


def json_escape(value: str) -> str:
    # 单行值转义：\ → \\ ，" → \" ；换行/制表按协议不出现（与 sh 的 tr -d 一致）
    return (
        value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "").replace("\r", "")
    )


def envelope(ok: bool, code: str, data_json: str, source: str, errors_json: str = "[]") -> str:
    ts = now_iso()
    dur = now_ms() - int(os.environ.get("CORE_CALL_START_MS", "0"))
    if dur < 0:
        dur = 0
    return (
        '{"ok":%s,"code":"%s","data":%s,"errors":%s,"warnings":[],'
        '"meta":{"ts":"%s","source":"%s","duration_ms":%d,"contract":"%s"}}'
        % (
            "true" if ok else "false",
            code,
            data_json,
            errors_json,
            json_escape(ts),
            json_escape(source),
            dur,
            CORE_CONTRACT_VERSION,
        )
    )


def read_trace() -> str:
    try:
        with open(os.path.join(STATE, "trace"), encoding="utf-8") as fh:
            return fh.readline().rstrip("\n") or "-"
    except OSError:
        return "-"


def emit_event(level: str, source: str, code: str, msg: str, fields: str = "") -> None:
    line = 'ts=%s level=%s source=%s trace=%s code=%s msg="%s"%s' % (
        now_iso(),
        level,
        source,
        read_trace(),
        code or "-",
        msg,
        fields,
    )
    try:
        with open(os.path.join(STATE, "events.log"), "a", encoding="utf-8") as fh:
            fh.write(line + "\n")
    except OSError:
        pass  # 尽力落盘：事件流文件不可写不阻断 stderr 事件（与 sh 版 tee 行为一致）
    print(line, file=sys.stderr)


def fail(code: str, msg: str) -> int:
    rc = exit_of_code(code)
    emit_event("ERROR", source_of_code(code), code, msg)
    if CORE_JSON_MODE:
        print(
            envelope(
                False,
                code,
                "{}",
                source_of_code(code),
                '[{"code":"%s","message":"%s"}]' % (json_escape(code), json_escape(msg)),
            )
        )
    return rc


def out_json(ok: bool, code: str, data_json: str, source: str) -> int:
    print(envelope(ok, code, data_json, source))
    return 0


# ── 参数解析 ──────────────────────────────────────────────────────
class Args:
    """位置参数 + --flag value / --bool / --field K=V（可重复）"""

    def __init__(self, argv):
        self.positional = []
        self.flags = {}
        self.fields = []
        self.json = False
        i = 0
        while i < len(argv):
            token = argv[i]
            if token == "--json":
                self.json = True
                i += 1
            elif token == "--field":
                self.fields.append(argv[i + 1])
                i += 2
            elif token.startswith("--") and i + 1 < len(argv):
                self.flags[token[2:]] = argv[i + 1]
                i += 2
            else:
                self.positional.append(token)
                i += 1

    def flag(self, name, default=""):
        return self.flags.get(name, default)


# ── evt：事件与日志 ───────────────────────────────────────────────
def evt_emit(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    level = args.flag("level")
    source = args.flag("source")
    msg = args.flag("msg")
    code = args.flag("code")
    if not level or not source or not msg:
        return fail("CORE-EVT-001", "事件必需字段缺失（level/source/msg）")
    if level not in ("DEBUG", "INFO", "WARN", "ERROR"):
        return fail("CORE-EVT-002", "事件级别非法: %s" % level)
    masked = ""
    for field in args.fields:
        key, _, value = field.partition("=")
        if key.lower() in ("token", "key", "secret", "password"):
            value = "***"
        masked += " %s=%s" % (key, value)
    emit_event(level, source, code or "-", msg, " fields=[%s ]" % masked if masked else "")
    if args.json:
        return out_json(True, "CORE-EVT-000", "{}", "core.evt")
    return 0


def _log_shell(level, argv):
    args = Args(argv)
    parts = ["--level", level, "--source", "core.evt", "--msg", args.flag("msg")]
    for field in args.fields:
        parts += ["--field", field]
    if args.json:
        parts.append("--json")
    return evt_emit(parts)


def log_info(argv):
    return _log_shell("INFO", argv)


def log_warn(argv):
    return _log_shell("WARN", argv)


def log_error(argv):
    return _log_shell("ERROR", argv)


def log_debug(argv):
    return _log_shell("DEBUG", argv)


def evt_set_trace(argv):
    args = Args(argv)
    global CORE_JSON_MODE
    CORE_JSON_MODE = args.json
    trace = args.positional[0] if args.positional else ""
    if not trace:
        trace = "evt-%s-%s" % (datetime.datetime.now().strftime("%Y%m%d%H%M%S"), rand4())
    with open(os.path.join(STATE, "trace"), "w", encoding="utf-8") as fh:
        fh.write(trace + "\n")
    emit_event("INFO", "core.evt", "-", "追踪标识已设置: %s" % trace)
    if args.json:
        return out_json(True, "CORE-EVT-000", '{"trace":"%s"}' % json_escape(trace), "core.evt")
    print("trace=%s" % trace)
    return 0


def _events_line_count() -> int:
    try:
        with open(os.path.join(STATE, "events.log"), encoding="utf-8") as fh:
            return sum(1 for _ in fh)
    except OSError:
        return 0


def _captures_load():
    path = os.path.join(STATE, "captures.tsv")
    rows = []
    try:
        with open(path, encoding="utf-8") as fh:
            for line in fh:
                parts = line.split()
                if len(parts) == 2:
                    rows.append((parts[0], int(parts[1])))
    except OSError:
        pass
    return rows


def _captures_store(rows):
    path = os.path.join(STATE, "captures.tsv")
    tmp = path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        for item_id, start in rows:
            fh.write("%s %d\n" % (item_id, start))
    os.replace(tmp, path)


def evt_capture_begin(argv):
    args = Args(argv)
    global CORE_JSON_MODE
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-EVT-001", "缺少检查项标识")
    item_id = args.positional[0]
    start = _events_line_count() + 1
    rows = [row for row in _captures_load() if row[0] != item_id]
    rows.append((item_id, start))
    _captures_store(rows)
    emit_event("INFO", "core.evt", "-", "开始捕获: %s（自第 %d 行）" % (item_id, start))
    if args.json:
        return out_json(True, "CORE-EVT-000", '{"item_id":"%s"}' % json_escape(item_id), "core.evt")
    print("item_id=%s" % item_id)
    return 0


def evt_capture_end(argv):
    args = Args(argv)
    global CORE_JSON_MODE
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-EVT-001", "缺少检查项标识")
    item_id = args.positional[0]
    rows = _captures_load()
    start = None
    rest = []
    for row in rows:
        if row[0] == item_id and start is None:
            start = row[1]
        else:
            rest.append(row)
    if start is None:
        return fail("CORE-EVT-001", "捕获未开始: %s" % item_id)
    _captures_store(rest)
    end = _events_line_count()
    with open(os.path.join(STATE, "ranges.tsv"), "a", encoding="utf-8") as fh:
        fh.write("%s %d %d\n" % (item_id, start, end))
    emit_event("INFO", "core.evt", "-", "结束捕获: %s（%d-%d）" % (item_id, start, end))
    if args.json:
        return out_json(True, "CORE-EVT-000", '{"from":%d,"to":%d}' % (start, end), "core.evt")
    print("from=%d" % start)
    print("to=%d" % end)
    return 0


# ── report：报告 ──────────────────────────────────────────────────
def _rpt_env(key):
    try:
        with open(os.path.join(STATE, "report.env"), encoding="utf-8") as fh:
            for line in fh:
                if line.startswith(key + "="):
                    return line.rstrip("\n")[len(key) + 1 :]
    except OSError:
        pass
    return ""


def _rpt_sum(key):
    try:
        with open(os.path.join(STATE, "report.summary"), encoding="utf-8") as fh:
            for line in fh:
                if line.startswith(key + "="):
                    return line.rstrip("\n")[len(key) + 1 :]
    except OSError:
        pass
    return ""


def _rpt_items():
    items_dir = os.path.join(STATE, "report.items")
    out = []
    if os.path.isdir(items_dir):
        for name in sorted(os.listdir(items_dir)):
            item = {}
            with open(os.path.join(items_dir, name), encoding="utf-8") as fh:
                for line in fh:
                    key, _, value = line.rstrip("\n").partition("=")
                    item[key] = value
            out.append(item)
    return out


def rpt_init(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    kind = args.positional[0] if args.positional else ""
    solution = args.flag("solution")
    host = args.flag("host")
    if kind not in ("preflight", "verify", "test", "deploy"):
        return fail("CORE-REP-002", "报告类型不受支持: %s" % kind)
    if not solution or not host:
        return fail("CORE-REP-002", "报告目标缺失（solution/host）")
    items_dir = os.path.join(STATE, "report.items")
    if os.path.isdir(items_dir):
        shutil.rmtree(items_dir)
    os.makedirs(items_dir, exist_ok=True)
    with open(os.path.join(STATE, "report.env"), "w", encoding="utf-8") as fh:
        fh.write("kind=%s\nsolution=%s\nhost=%s\n" % (kind, solution, host))
    summary_path = os.path.join(STATE, "report.summary")
    if os.path.exists(summary_path):
        os.remove(summary_path)
    emit_event("INFO", "core.report", "-", "报告已初始化: %s target=%s/%s" % (kind, solution, host))
    if args.json:
        return out_json(
            True,
            "CORE-REP-000",
            '{"kind":"%s","solution":"%s","host":"%s"}'
            % (json_escape(kind), json_escape(solution), json_escape(host)),
            "core.report",
        )
    print("kind=%s" % kind)
    print("solution=%s" % solution)
    print("host=%s" % host)
    return 0


def rpt_item(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if len(args.positional) < 3:
        return fail("CORE-REP-002", "检查项参数缺失")
    item_id, name, status = args.positional[0], args.positional[1], args.positional[2]
    fix = args.flag("fix")
    detail = args.flag("detail")
    duration = args.flag("duration-ms")
    if not os.path.isfile(os.path.join(STATE, "report.env")):
        return fail("CORE-REP-002", "报告未初始化")
    if status not in ("PASS", "FAIL", "SKIP"):
        return fail("CORE-REP-002", "检查项状态非法: %s" % status)
    if status == "FAIL" and not fix:
        return fail("CORE-REP-001", "检查项 %s 状态为 FAIL 但未给修复建议" % item_id)
    items_dir = os.path.join(STATE, "report.items")
    existing = sorted(os.listdir(items_dir)) if os.path.isdir(items_dir) else []
    idx_path = os.path.join(items_dir, "%04d" % (len(existing) + 1))
    lines = [
        "id=%s" % item_id,
        "name=%s" % name,
        "status=%s" % status,
        "detail=%s" % detail,
        "fix=%s" % fix,
    ]
    if duration:
        lines.append("duration_ms=%s" % duration)
    # 捕获区间存在则自动附 log_ref
    log_ref = None
    try:
        with open(os.path.join(STATE, "ranges.tsv"), encoding="utf-8") as fh:
            for line in fh:
                parts = line.split()
                if len(parts) == 3 and parts[0] == item_id:
                    log_ref = "%s#%s-%s" % (read_trace(), parts[1], parts[2])
                    break
    except OSError:
        pass
    if log_ref:
        lines.append("log_ref=%s" % log_ref)
    with open(idx_path, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines) + "\n")
    emit_event("INFO", "core.report", "-", "检查项已追加: %s [%s]" % (item_id, status))
    if args.json:
        return out_json(
            True,
            "CORE-REP-000",
            '{"id":"%s","status":"%s"}' % (json_escape(item_id), status),
            "core.report",
        )
    print("id=%s" % item_id)
    print("status=%s" % status)
    return 0


def _rpt_finish_internal():
    items = _rpt_items()
    if not items:
        return False
    passed = sum(1 for item in items if item.get("status") == "PASS")
    failed = sum(1 for item in items if item.get("status") == "FAIL")
    skipped = sum(1 for item in items if item.get("status") == "SKIP")
    if failed > 0:
        verdict = "FAILED"
    elif passed > 0:
        verdict = "PASSED"
    else:
        verdict = "SKIPPED"
    with open(os.path.join(STATE, "report.summary"), "w", encoding="utf-8") as fh:
        fh.write(
            "total=%d\npass=%d\nfail=%d\nskip=%d\nverdict=%s\n"
            % (len(items), passed, failed, skipped, verdict)
        )
    return True


def rpt_finish(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not os.path.isfile(os.path.join(STATE, "report.env")):
        return fail("CORE-REP-002", "报告未初始化")
    if not _rpt_finish_internal():
        return fail("CORE-REP-003", "报告不含任何条目")
    verdict = _rpt_sum("verdict")
    emit_event("INFO", "core.report", "-", "报告收尾: verdict=%s" % verdict)
    if args.json:
        return out_json(
            True,
            "CORE-REP-000",
            '{"total":%s,"pass":%s,"fail":%s,"skip":%s,"verdict":"%s"}'
            % (
                _rpt_sum("total"),
                _rpt_sum("pass"),
                _rpt_sum("fail"),
                _rpt_sum("skip"),
                verdict,
            ),
            "core.report",
        )
    with open(os.path.join(STATE, "report.summary"), encoding="utf-8") as fh:
        sys.stdout.write(fh.read())
    return 0


# 规范 YAML 渲染（report.yaml 唯一源），与 sh 版逐行一致
def _rpt_render_yaml():
    trace = read_trace()
    lines = [
        "schema: report/v1",
        'kind: "%s"' % json_escape(_rpt_env("kind")),
        'trace: "%s"' % json_escape(trace),
        "target:",
        '  solution: "%s"' % json_escape(_rpt_env("solution")),
        '  host: "%s"' % json_escape(_rpt_env("host")),
        "summary: {total: %s, pass: %s, fail: %s, skip: %s, verdict: %s}"
        % (
            _rpt_sum("total"),
            _rpt_sum("pass"),
            _rpt_sum("fail"),
            _rpt_sum("skip"),
            _rpt_sum("verdict"),
        ),
        "items:",
    ]
    for item in _rpt_items():
        lines.append('  - id: "%s"' % json_escape(item.get("id", "")))
        lines.append('    name: "%s"' % json_escape(item.get("name", "")))
        lines.append("    status: %s" % item.get("status", ""))
        lines.append('    detail: "%s"' % json_escape(item.get("detail", "")))
        lines.append('    fix: "%s"' % json_escape(item.get("fix", "")))
        if item.get("duration_ms"):
            lines.append("    duration_ms: %s" % item["duration_ms"])
        if item.get("log_ref"):
            lines.append('    log_ref: "%s"' % json_escape(item["log_ref"]))
    return "\n".join(lines) + "\n"


def _yaml_unescape(value: str) -> str:
    out = []
    i = 0
    while i < len(value):
        ch = value[i]
        if ch == "\\" and i + 1 < len(value):
            nxt = value[i + 1]
            if nxt == '"':
                out.append('"')
                i += 2
                continue
            if nxt == "\\":
                out.append("\\")
                i += 2
                continue
        out.append(ch)
        i += 1
    return "".join(out)


def _rpt_parse_yaml(path: str):
    """解析自家规范产出的 report.yaml（行式约定），结果落 STATE/parsed/。
    schema 非 report/v1 → CORE-REP-002。"""
    try:
        with open(path, encoding="utf-8") as fh:
            text = fh.read()
    except OSError:
        return fail("CORE-REP-002", "报告文件不可读: %s" % path)
    schema = ""
    for line in text.splitlines():
        if line.startswith("schema: "):
            schema = line[len("schema: ") :]
            break
    if schema != "report/v1":
        return fail("CORE-REP-002", "报告 schema 版本不受支持: %s" % schema)
    parsed_dir = os.path.join(STATE, "parsed")
    if os.path.isdir(parsed_dir):
        shutil.rmtree(parsed_dir)
    os.makedirs(os.path.join(parsed_dir, "items"), exist_ok=True)
    header = {"schema": "report/v1"}
    summary = {}
    items = []
    current = None
    mode = "head"
    for line in text.splitlines():
        if line == "items:":
            mode = "items"
            continue
        if mode == "head":
            m = re.match(r'^kind: "(.*)"$', line)
            if m:
                header["kind"] = _yaml_unescape(m.group(1))
                continue
            m = re.match(r'^trace: "(.*)"$', line)
            if m:
                header["trace"] = _yaml_unescape(m.group(1))
                continue
            m = re.match(r'^  solution: "(.*)"$', line)
            if m:
                header["solution"] = _yaml_unescape(m.group(1))
                continue
            m = re.match(r'^  host: "(.*)"$', line)
            if m:
                header["host"] = _yaml_unescape(m.group(1))
                continue
            m = re.match(
                r"^summary: \{total: (\d+), pass: (\d+), fail: (\d+), skip: (\d+), verdict: ([A-Z]+)\}$",
                line,
            )
            if m:
                summary = {
                    "total": m.group(1),
                    "pass": m.group(2),
                    "fail": m.group(3),
                    "skip": m.group(4),
                    "verdict": m.group(5),
                }
                continue
        else:
            m = re.match(r'^  - id: "(.*)"$', line)
            if m:
                current = {"id": _yaml_unescape(m.group(1))}
                items.append(current)
                continue
            if current is None:
                continue
            m = re.match(r'^    name: "(.*)"$', line)
            if m:
                current["name"] = _yaml_unescape(m.group(1))
                continue
            m = re.match(r"^    status: (\S+)$", line)
            if m:
                current["status"] = m.group(1)
                continue
            m = re.match(r'^    detail: "(.*)"$', line)
            if m:
                current["detail"] = _yaml_unescape(m.group(1))
                continue
            m = re.match(r'^    fix: "(.*)"$', line)
            if m:
                current["fix"] = _yaml_unescape(m.group(1))
                continue
            m = re.match(r"^    duration_ms: (\d+)$", line)
            if m:
                current["duration_ms"] = m.group(1)
                continue
            m = re.match(r'^    log_ref: "(.*)"$', line)
            if m:
                current["log_ref"] = _yaml_unescape(m.group(1))
                continue
    with open(os.path.join(parsed_dir, "header.env"), "w", encoding="utf-8") as fh:
        fh.write("schema=report/v1\n")
        for key in ("kind", "trace", "solution", "host"):
            fh.write("%s=%s\n" % (key, header.get(key, "")))
        for key in ("total", "pass", "fail", "skip", "verdict"):
            fh.write("%s=%s\n" % (key, summary.get(key, "")))
    for index, item in enumerate(items, start=1):
        path = os.path.join(parsed_dir, "items", "%04d" % index)
        keys = ["id", "name", "status", "detail", "fix", "duration_ms", "log_ref"]
        with open(path, "w", encoding="utf-8") as fh:
            for key in keys:
                if key in item:
                    fh.write("%s=%s\n" % (key, item[key]))
    return 0


def _parsed_header(key):
    try:
        with open(os.path.join(STATE, "parsed", "header.env"), encoding="utf-8") as fh:
            for line in fh:
                if line.startswith(key + "="):
                    return line.rstrip("\n")[len(key) + 1 :]
    except OSError:
        pass
    return ""


def _parsed_items():
    items_dir = os.path.join(STATE, "parsed", "items")
    out = []
    if os.path.isdir(items_dir):
        for name in sorted(os.listdir(items_dir)):
            item = {}
            with open(os.path.join(items_dir, name), encoding="utf-8") as fh:
                for line in fh:
                    key, _, value = line.rstrip("\n").partition("=")
                    item[key] = value
            out.append(item)
    return out


# 由 parsed/（同一份 yaml 的回读）渲染 JSON，与 sh 版键序一致
def _rpt_render_json():
    items = _parsed_items()
    parts = [
        '{"schema":"report/v1","kind":"%s","trace":"%s","target":{"solution":"%s","host":"%s"},'
        '"summary":{"total":%s,"pass":%s,"fail":%s,"skip":%s,"verdict":"%s"},"items":['
        % (
            json_escape(_parsed_header("kind")),
            json_escape(_parsed_header("trace")),
            json_escape(_parsed_header("solution")),
            json_escape(_parsed_header("host")),
            _parsed_header("total") or "0",
            _parsed_header("pass") or "0",
            _parsed_header("fail") or "0",
            _parsed_header("skip") or "0",
            _parsed_header("verdict"),
        )
    ]
    first = True
    for item in items:
        if not first:
            parts.append(",")
        first = False
        chunk = '{"id":"%s","name":"%s","status":"%s","detail":"%s","fix":"%s"' % (
            json_escape(item.get("id", "")),
            json_escape(item.get("name", "")),
            item.get("status", ""),
            json_escape(item.get("detail", "")),
            json_escape(item.get("fix", "")),
        )
        if item.get("duration_ms"):
            chunk += ',"duration_ms":%s' % item["duration_ms"]
        if item.get("log_ref"):
            chunk += ',"log_ref":"%s"' % json_escape(item["log_ref"])
        chunk += "}"
        parts.append(chunk)
    parts.append("]}\n")
    return "".join(parts)


# 由 parsed/ 渲染 Markdown（md 中信息不超出 yaml），与 sh 版逐行一致
def _rpt_render_md():
    def cell(value):
        return str(value).replace("|", "\\|")

    lines = [
        "# %s 报告" % _parsed_header("kind"),
        "",
        "- schema: report/v1",
        "- trace: %s" % _parsed_header("trace"),
        "- target: solution=%s host=%s" % (_parsed_header("solution"), _parsed_header("host")),
        "- summary: total=%s pass=%s fail=%s skip=%s verdict=%s"
        % (
            _parsed_header("total"),
            _parsed_header("pass"),
            _parsed_header("fail"),
            _parsed_header("skip"),
            _parsed_header("verdict"),
        ),
        "",
        "| id | name | status | detail | fix |",
        "| --- | --- | --- | --- | --- |",
    ]
    for item in _parsed_items():
        lines.append(
            "| %s | %s | %s | %s | %s |"
            % (
                cell(item.get("id", "")),
                cell(item.get("name", "")),
                item.get("status", ""),
                cell(item.get("detail", "")),
                cell(item.get("fix", "")),
            )
        )
    return "\n".join(lines) + "\n"


def rpt_write(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-REP-002", "缺少输出目录")
    out_dir = args.positional[0]
    if not os.path.isfile(os.path.join(STATE, "report.env")):
        return fail("CORE-REP-002", "报告未初始化")
    _rpt_finish_internal()  # 写出前自动补齐汇总（幂等）
    buf = io.StringIO()
    old_stdout = sys.stdout
    sys.stdout = buf
    try:
        rc = fs_ensure_dir([out_dir])
    finally:
        sys.stdout = old_stdout
    if rc != 0:
        return fail("CORE-FS-001", "报告输出目录不可写: %s" % out_dir)
    yaml_path = os.path.join(out_dir, "report.yaml")
    json_path = os.path.join(out_dir, "report.json")
    md_path = os.path.join(out_dir, "report.md")
    draft = os.path.join(STATE, "report.draft.yaml")
    with open(draft, "w", encoding="utf-8") as fh:
        fh.write(_rpt_render_yaml())
    # 内容经 stdin 传入 fs_write_atomic（与 sh 版同一协议），内部数据输出不进本函数 stdout
    stdin_payload = open(draft, "rb")
    old_stdout = sys.stdout
    sys.stdout = buf
    try:
        sys.stdin = stdin_payload
        rc = fs_write_atomic([yaml_path, "--mode", "0644"])
    finally:
        sys.stdout = old_stdout
        sys.stdin = sys.__stdin__
        stdin_payload.close()
    if rc != 0:
        os.remove(draft)
        return fail("CORE-FS-001", "报告 YAML 落盘失败: %s" % yaml_path)
    os.remove(draft)
    # json 与 md 由同一份 yaml 渲染（contracts/core.yaml consistency_rule）
    rc = _rpt_parse_yaml(yaml_path)
    if rc != 0:
        return fail("CORE-FS-001", "报告 YAML 回读失败")
    with open(json_path + ".tmp", "w", encoding="utf-8") as fh:
        fh.write(_rpt_render_json())
    os.replace(json_path + ".tmp", json_path)
    with open(md_path + ".tmp", "w", encoding="utf-8") as fh:
        fh.write(_rpt_render_md())
    os.replace(md_path + ".tmp", md_path)
    emit_event("INFO", "core.report", "-", "报告已落盘: %s" % yaml_path)
    if args.json:
        return out_json(
            True,
            "CORE-REP-000",
            '{"yaml_path":"%s","json_path":"%s","md_path":"%s"}'
            % (json_escape(yaml_path), json_escape(json_path), json_escape(md_path)),
            "core.report",
        )
    print("yaml_path=%s" % yaml_path)
    print("json_path=%s" % json_path)
    print("md_path=%s" % md_path)
    return 0


def rpt_render_md(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-REP-002", "缺少报告路径")
    path = args.positional[0]
    if not os.path.isfile(path):
        return fail("CORE-REP-002", "报告文件不可读: %s" % path)
    rc = _rpt_parse_yaml(path)
    if rc != 0:
        return rc  # schema 不支持已在解析中经 fail 报 CORE-REP-002
    emit_event("INFO", "core.report", "-", "报告重新渲染: %s" % path)
    if args.json:
        return out_json(
            True,
            "CORE-REP-000",
            '{"md":"%s"}' % json_escape(_rpt_render_md()),
            "core.report",
        )
    sys.stdout.write(_rpt_render_md())
    return 0


# ── fs：文件系统 ──────────────────────────────────────────────────
def _read_stdin_bytes() -> bytes:
    try:
        return sys.stdin.buffer.read()
    except AttributeError:
        data = sys.stdin.read()
        return data if isinstance(data, bytes) else data.encode("utf-8")


def fs_write_atomic(argv, data=None):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-FS-001", "缺少目标路径")
    path = args.positional[0]
    mode = args.flag("mode", "0600")
    owner = args.flag("owner")
    directory = os.path.dirname(path) or "."
    if not os.path.isdir(directory):
        return fail("CORE-FS-001", "目标目录不存在: %s" % directory)
    tmp = os.path.join(directory, ".core-atomic.%d" % os.getpid())
    try:
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    except OSError:
        return fail("CORE-FS-001", "目标路径不可写: %s" % directory)
    try:
        # data 缺省时读 stdin（CLI 语义）；内部调用（token_set）直接传字节，避免二次读 stdin
        if data is None:
            data = _read_stdin_bytes()
        if os.environ.get("CORE_FAULT_WRITE") == "1":
            raise OSError("injected write failure")
        os.write(fd, data)
    except OSError:
        os.close(fd)
        if os.path.exists(tmp):
            os.remove(tmp)
        return fail("CORE-FS-004", "原子写中途失败")
    os.close(fd)
    if os.environ.get("CORE_FAULT_CHMOD") == "1":
        if os.path.exists(tmp):
            os.remove(tmp)
        return fail("CORE-FS-002", "权限收敛失败（注入）")
    try:
        os.chmod(tmp, int(mode, 8))
    except OSError:
        if os.path.exists(tmp):
            os.remove(tmp)
        return fail("CORE-FS-002", "权限收敛失败")
    if owner:
        try:
            uid, gid = _resolve_owner(owner)
            os.chown(tmp, uid, gid)
        except (OSError, KeyError):
            if os.path.exists(tmp):
                os.remove(tmp)
            return fail("CORE-FS-003", "属主变更失败")
    if os.environ.get("CORE_FAULT_RENAME_EXDEV") == "1":
        if os.path.exists(tmp):
            os.remove(tmp)
        return fail("CORE-FS-004", "跨文件系统改名失败（注入）")
    try:
        os.replace(tmp, path)
    except OSError:
        if os.path.exists(tmp):
            os.remove(tmp)
        return fail("CORE-FS-001", "改名落位失败: %s" % path)
    emit_event("INFO", "core.fs", "-", "原子写入完成: %s" % path)
    if args.json:
        return out_json(
            True, "CORE-FS-000", '{"path":"%s","mode":"%s"}' % (json_escape(path), mode), "core.fs"
        )
    print("path=%s" % path)
    print("mode=%s" % mode)
    return 0


def _resolve_owner(owner: str):
    uid, gid = None, None
    user, _, group = owner.partition(":")
    if user:
        uid = int(user) if user.isdigit() else pwd.getpwnam(user).pw_uid
    if group:
        import grp

        gid = int(group) if group.isdigit() else grp.getgrnam(group).gr_gid
    if uid is None or gid is None:
        stat = os.stat(".")
        uid = uid if uid is not None else stat.st_uid
        gid = gid if gid is not None else stat.st_gid
    return uid, gid


def fs_ensure_dir(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-FS-001", "缺少目录路径")
    path = args.positional[0]
    mode = args.flag("mode", "0755")
    owner = args.flag("owner")
    if os.path.exists(path) and not os.path.isdir(path):
        return fail("CORE-FS-001", "路径存在且非目录: %s" % path)
    if not os.path.isdir(path):
        try:
            os.makedirs(path)
            os.chmod(path, int(mode, 8))
            if owner:
                uid, gid = _resolve_owner(owner)
                os.chown(path, uid, gid)
        except OSError:
            if not os.path.isdir(path):
                return fail("CORE-FS-001", "目录创建失败: %s" % path)
            return fail("CORE-FS-002", "权限收敛失败")
    else:
        try:
            os.chmod(path, int(mode, 8))
            if owner:
                uid, gid = _resolve_owner(owner)
                os.chown(path, uid, gid)
        except OSError:
            return fail("CORE-FS-002", "权限收敛失败")
    emit_event("INFO", "core.fs", "-", "目录已就绪: %s" % path)
    if args.json:
        return out_json(
            True, "CORE-FS-000", '{"path":"%s","mode":"%s"}' % (json_escape(path), mode), "core.fs"
        )
    print("path=%s" % path)
    print("mode=%s" % mode)
    return 0


def fs_chown_recursive(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if len(args.positional) < 2:
        return fail("CORE-FS-003", "参数缺失")
    path, owner = args.positional[0], args.positional[1]
    if not os.path.exists(path):
        return fail("CORE-FS-003", "目标不存在: %s" % path)
    try:
        uid, gid = _resolve_owner(owner)
    except KeyError:
        return fail("CORE-FS-003", "属主无法解析: %s" % owner)
    failed = False
    for root, dirs, files in os.walk(path):
        for name in dirs + files:
            try:
                os.chown(os.path.join(root, name), uid, gid)
            except OSError:
                failed = True
        try:
            os.chown(root, uid, gid)
        except OSError:
            failed = True
    if failed:
        return fail("CORE-FS-003", "属主变更失败: %s" % path)
    emit_event("INFO", "core.fs", "-", "递归属主完成: %s → %s" % (path, owner))
    if args.json:
        return out_json(
            True,
            "CORE-FS-000",
            '{"path":"%s","owner":"%s"}' % (json_escape(path), json_escape(owner)),
            "core.fs",
        )
    print("path=%s" % path)
    print("owner=%s" % owner)
    return 0


def fs_check_secure(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-AUTH-004", "缺少文件路径")
    path = args.positional[0]
    expect = args.flag("expect-owner")
    import stat as stat_module

    if not os.path.isfile(path):
        return fail("CORE-AUTH-004", "凭据文件不存在: %s" % path)
    st = os.stat(path)
    mode = oct(stat_module.S_IMODE(st.st_mode))[2:]
    if stat_module.S_IMODE(st.st_mode) != 0o600:
        return fail("CORE-AUTH-004", "凭据文件权限过宽: %s（%s）" % (path, mode))
    if expect:
        expected_uid = int(expect) if expect.isdigit() else pwd.getpwnam(expect).pw_uid
        if st.st_uid != expected_uid:
            return fail("CORE-AUTH-004", "凭据文件属主不符: %s（期望 %s）" % (path, expect))
    elif st.st_uid != os.geteuid():
        return fail("CORE-AUTH-004", "凭据文件属主非当前用户: %s" % path)
    emit_event("INFO", "core.fs", "-", "凭据文件合规: %s" % path)
    owner = "%s:%s" % (pwd.getpwuid(st.st_uid).pw_name, _group_name(st.st_gid))
    if args.json:
        return out_json(
            True,
            "CORE-FS-000",
            '{"path":"%s","mode":"%s","owner":"%s"}' % (json_escape(path), mode, owner),
            "core.fs",
        )
    print("path=%s" % path)
    print("mode=%s" % mode)
    print("owner=%s" % owner)
    return 0


def _group_name(gid: int) -> str:
    import grp

    try:
        return grp.getgrgid(gid).gr_name
    except KeyError:
        return str(gid)


def fs_temp_cleanup(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if len(args.positional) < 2:
        return fail("CORE-FS-001", "参数缺失")
    directory, prefix = args.positional[0], args.positional[1]
    removed = 0
    if os.path.isdir(directory):
        for name in sorted(os.listdir(directory)):
            full = os.path.join(directory, name)
            if os.path.isfile(full) and name.startswith(prefix):
                os.remove(full)
                removed += 1
    emit_event(
        "INFO", "core.fs", "-", "临时文件清理完成: %s/%s*（removed=%d）" % (directory, prefix, removed)
    )
    if args.json:
        return out_json(True, "CORE-FS-000", '{"removed":%d}' % removed, "core.fs")
    print("removed=%d" % removed)
    return 0


# ── util / time / version ─────────────────────────────────────────
# ── auth：凭据（步骤 3）───────────────────────────────────────────
# 值统一经 stdin 传入，不进 argv；值不写入任何日志与事件。
# 归一规则（sh/py 一致）：先剥全部 \r，再剥尾部换行（字节级，与 tr/$(cat) 等价）。
def _token_normalize(data: bytes) -> bytes:
    return data.replace(b"\r", b"").rstrip(b"\n")


def token_get(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    var = args.positional[0] if args.positional else ""
    if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", var or ""):
        return fail("CORE-AUTH-001", "凭据变量名非法: %s" % var)
    file = args.flag("file")
    source = args.flag("source", "auto")
    value = b""
    got = ""
    if source in ("env", "auto"):
        raw = os.environ.get(var)
        if raw is not None:
            value = _token_normalize(raw.encode("utf-8", "surrogateescape"))
            if value:
                got = "env"
    if not got and source in ("file", "auto") and file:
        try:
            with open(file, "rb") as fh:
                value = _token_normalize(fh.read())
            if value:
                got = "file"
        except OSError:
            value = b""
    if not got:
        return fail("CORE-AUTH-001", "凭据为空: env 与文件双源均未取得值")
    emit_event("INFO", "core.auth", "-", "凭据已读取: var=%s 来源=%s" % (var, got))   # 值不进日志
    if args.json:
        return out_json(
            True,
            "CORE-AUTH-000",
            '{"value":"%s","source":"%s"}'
            % (json_escape(value.decode("utf-8", "replace")), got),
            "core.auth",
        )
    sys.stdout.buffer.write(b"value=" + value + b"\n")
    sys.stdout.buffer.flush()
    return 0


def token_set(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-AUTH-002", "目标文件未指定")
    path = args.positional[0]
    value = _token_normalize(_read_stdin_bytes())
    if value.startswith(b"CHANGE_ME_"):
        return fail("CORE-AUTH-002", "凭据为占位值: CHANGE_ME_*")
    if len(value) >= 2 and value.startswith(b"<") and value.endswith(b">"):
        return fail("CORE-AUTH-002", "凭据为占位值: <...>")
    if len(value) < 8:
        return fail("CORE-AUTH-003", "凭据长度不足: %d（最短 8）" % len(value))
    rc = fs_write_atomic([path, "--mode", "0600"], data=value)
    if rc != 0:
        return rc   # fs 失败码（如 CORE-FS-002）原样上抛（契约 returns 1.2）
    emit_event("INFO", "core.auth", "-", "凭据已写入: %s" % path)   # 值不进日志
    if args.json:
        return out_json(
            True,
            "CORE-AUTH-000",
            '{"file":"%s","mode":"0600"}' % json_escape(path),
            "core.auth",
        )
    print("file=%s" % path)
    print("mode=0600")
    return 0


def token_validate(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    min_raw = args.flag("min-length", "8")
    if not min_raw.isdigit():
        # 契约未声明该失败；按参数错误裸退 1（errors.yaml exit 1），sh 同
        print("token_validate: 非法最短长度: %s" % min_raw, file=sys.stderr)
        return 1
    min_len = int(min_raw)
    value = _token_normalize(_read_stdin_bytes())
    if not value:
        return fail("CORE-AUTH-001", "凭据为空")
    if value.startswith(b"CHANGE_ME_"):
        return fail("CORE-AUTH-002", "凭据为占位值: CHANGE_ME_*")
    if len(value) >= 2 and value.startswith(b"<") and value.endswith(b">"):
        return fail("CORE-AUTH-002", "凭据为占位值: <...>")
    if len(value) < min_len:
        return fail("CORE-AUTH-003", "凭据长度不足: %d（最短 %d）" % (len(value), min_len))
    emit_event("INFO", "core.auth", "-", "凭据校验通过（长度 %d）" % len(value))
    if args.json:
        return out_json(True, "CORE-AUTH-000", '{"length":%d}' % len(value), "core.auth")
    print("length=%d" % len(value))
    return 0


def token_mask(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    _read_stdin_bytes()   # 消费输入，内容不使用（长度信息也是泄露）
    emit_event("INFO", "core.auth", "-", "凭据已脱敏: ***")
    if args.json:
        return out_json(True, "CORE-AUTH-000", '{"masked":"***"}', "core.auth")
    print("masked=***")
    return 0


def token_delete(argv):
    global CORE_JSON_MODE
    force = "--force" in argv
    cleaned = [a for a in argv if a != "--force"]
    args = Args(cleaned)
    CORE_JSON_MODE = args.json
    path = args.positional[0] if args.positional else ""
    if not path:
        return fail("CORE-FS-001", "目标文件未指定")
    if not os.path.exists(path):
        emit_event("INFO", "core.auth", "-", "凭据文件本不存在: %s" % path)
        if args.json:
            return out_json(
                True,
                "CORE-AUTH-000",
                '{"file":"%s","exists":false}' % json_escape(path),
                "core.auth",
            )
        print("file=%s" % path)
        print("exists=false")
        return 0
    if not force:
        if sys.stdin.isatty():
            sys.stderr.write("确认删除凭据文件 %s? [y/N] " % path)
            sys.stderr.flush()
            ans = ""
            try:
                with open("/dev/tty") as fh:
                    ans = fh.readline().strip()
            except OSError:
                ans = ""
            if ans not in ("y", "Y", "yes", "YES", "Yes"):
                return fail("DEPLOY-USR-001", "用户中止: 未确认删除 %s" % path)
        else:
            return fail("CONF-001", "非交互模式需要确认: 删除 %s（--force 跳过）" % path)
    try:
        os.remove(path)
    except OSError:
        return fail("CORE-FS-001", "凭据文件删除失败: %s" % path)
    emit_event("INFO", "core.auth", "-", "凭据文件已删除: %s" % path)
    if args.json:
        return out_json(
            True,
            "CORE-AUTH-000",
            '{"file":"%s","exists":false}' % json_escape(path),
            "core.auth",
        )
    print("file=%s" % path)
    print("exists=false")
    return 0


def util_probe_tcp(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if len(args.positional) < 2:
        return fail("CORE-UTIL-001", "探测参数缺失")
    host, port = args.positional[0], args.positional[1]
    timeout = float(args.flag("timeout-s", "2"))
    reachable = False
    try:
        sock = socket.create_connection((host, int(port)), timeout=timeout)
        sock.close()
        reachable = True
    except socket.timeout:
        return fail("CORE-UTIL-002", "端口探测超时: %s:%s（%ss）" % (host, port, timeout))
    except OSError:
        reachable = False
    if reachable:
        emit_event("INFO", "core.util", "-", "端口可达: %s:%s" % (host, port))
        if args.json:
            return out_json(
                True,
                "CORE-UTIL-000",
                '{"host":"%s","port":%s,"reachable":true}' % (json_escape(host), port),
                "core.util",
            )
        print("host=%s" % host)
        print("port=%s" % port)
        print("reachable=true")
        return 0
    # 契约声明：不通 = 退出 1 且无语义码（非错误结果），事件流仍记录
    emit_event("INFO", "core.util", "-", "端口不可达: %s:%s" % (host, port))
    return 1


def util_disk_free(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-FS-001", "缺少路径")
    path = args.positional[0]
    # 路径不存在时回退至最近存在的祖先目录（契约仅声明成功返回）
    probe = path
    while probe != "/" and not os.path.exists(probe):
        probe = os.path.dirname(probe) or "/"
    try:
        free_mb = shutil.disk_usage(probe).free // (1024 * 1024)
    except OSError:
        return fail("CORE-FS-001", "磁盘余量不可得: %s" % path)
    emit_event("INFO", "core.util", "-", "磁盘余量: %s → %dMB" % (path, free_mb))
    if args.json:
        return out_json(
            True,
            "CORE-UTIL-000",
            '{"free_mb":%d,"path":"%s"}' % (free_mb, json_escape(path)),
            "core.util",
        )
    print("free_mb=%d" % free_mb)
    print("path=%s" % path)
    return 0


def util_rand(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    length = args.flag("len", "16")
    charset = args.flag("charset", "a-zA-Z0-9")
    if not length.isdigit() or int(length) <= 0:
        return fail("CORE-UTIL-001", "随机长度非法: %s" % length)
    need = int(length)
    if os.environ.get("CORE_FAULT_URANDOM") == "1" or not os.access("/dev/urandom", os.R_OK):
        return fail("CORE-UTIL-001", "随机源不可用: /dev/urandom")
    try:
        rx = re.compile("[^" + charset + "]")
    except re.error:
        return fail("CORE-UTIL-001", "随机源不可用: 产出不足（检查字符集语法）")
    filtered = ""
    with open("/dev/urandom", "rb") as fh:
        while len(filtered) < need:
            chunk = fh.read(4096)
            if not chunk:
                break
            filtered += rx.sub("", chunk.decode("latin-1"))   # 字节级过滤，与 tr -dc 等价
    value = filtered[:need]
    if len(value) != need:
        return fail("CORE-UTIL-001", "随机源不可用: 产出不足（检查字符集语法）")
    emit_event("INFO", "core.util", "-", "随机串已生成: len=%d" % need)
    if args.json:
        return out_json(
            True,
            "CORE-UTIL-000",
            '{"value":"%s","len":%d}' % (json_escape(value), need),
            "core.util",
        )
    print("value=%s" % value)
    return 0


def util_sanitize(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    value = args.positional[0] if args.positional else ""
    pattern = args.flag("pattern", "[a-z0-9-]")
    cls = pattern
    if len(cls) >= 2 and cls.startswith("[") and cls.endswith("]"):
        cls = cls[1:-1]
    try:
        rx = re.compile("[^" + cls + "]")
    except re.error:
        return fail("CORE-UTIL-001", "净化字符集非法: %s" % pattern)
    result = rx.sub("", value)
    emit_event("INFO", "core.util", "-", "字符串已净化: 保留 %d 字符" % len(result))
    if args.json:
        return out_json(
            True,
            "CORE-UTIL-000",
            '{"value":"%s"}' % json_escape(result),
            "core.util",
        )
    print("value=%s" % result)
    return 0


def util_retry(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    max_raw = args.flag("max", "3")
    delay_raw = args.flag("delay-s", "1")
    # "--" 分隔符：其后全部作为子命令；未给分隔符时取剩余位置参数
    if "--" in argv:
        idx = argv.index("--")
        head, tail = argv[:idx], argv[idx + 1 :]
        sub = Args(head)
        cmd = tail
    else:
        cmd = args.positional
    if not cmd:
        return fail("CORE-UTIL-001", "重试命令未指定")
    if not max_raw.isdigit() or int(max_raw) <= 0:
        return fail("CORE-UTIL-001", "重试上限非法: %s" % max_raw)
    if not delay_raw.isdigit():
        return fail("CORE-UTIL-001", "重试间隔非法: %s" % delay_raw)
    max_n, delay_n = int(max_raw), int(delay_raw)
    attempts = 0
    rc = 1
    while attempts < max_n:
        attempts += 1
        # 子命令 stdout 归并到 stderr，保数据流纯净（与 sh "$@" >&2 一致）；
        # 命令不存在时 sh 得 rc=127，py 以 OSError 对齐
        try:
            rc = subprocess.run(cmd, stdout=sys.stderr).returncode
        except OSError:
            rc = 127
        if rc == 0:
            break
        if attempts < max_n and delay_n > 0:
            time.sleep(delay_n * attempts)   # 退避 = delay × 已失败次数
    if rc == 0:
        emit_event("INFO", "core.util", "-", "重试成功: 第 %d 次尝试" % attempts)
        if args.json:
            return out_json(True, "CORE-UTIL-000", '{"attempts":%d}' % attempts, "core.util")
        print("attempts=%d" % attempts)
        return 0
    # 契约声明：重试耗尽 = 退出 1 且无语义码（非错误结果），事件流仍记录
    emit_event("INFO", "core.util", "-", "重试耗尽: 共 %d 次" % attempts)
    return 1


def time_now_iso(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    ts = now_iso()
    emit_event("INFO", "core.time", "-", "当前时刻: %s" % ts)
    if args.json:
        return out_json(True, "CORE-TIME-000", '{"ts":"%s"}' % ts, "core.time")
    print("ts=%s" % ts)
    return 0


_TIME_RE = re.compile(
    r"^([0-9]{4})-([0-9]{2})-([0-9]{2})[T ]([0-9]{2}):([0-9]{2}):([0-9]{2})$"
)
_TZ_RE = re.compile(r"(Z|[+-][0-9]{2}:[0-9]{2})$")


def _days_from_civil(y: int, m: int, d: int) -> int:
    # Hinnant days_from_civil：1/2 月归前一年；y ≥ 1；与 sh 整除语义一致（正数域）
    if m <= 2:
        y -= 1
    era = y // 400
    yoe = y - era * 400
    mp = (m + 9) % 12
    doy = (153 * mp + 2) // 5 + d - 1
    doe = yoe * 365 + yoe // 4 - yoe // 100 + doy
    return era * 146097 + doe - 719468


def time_to_epoch(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    iso = args.positional[0] if args.positional else ""
    tail = iso
    tz = ""
    m = _TZ_RE.search(tail)
    if m:
        tz = m.group(1)
        tail = tail[: len(tail) - len(tz)]
    base = _TIME_RE.fullmatch(tail)
    if not base:
        return fail("CORE-TIME-001", "时间格式无法解析: %s" % iso)
    y = int(base.group(1))
    mo = int(base.group(2))
    d = int(base.group(3))
    h = int(base.group(4))
    mi = int(base.group(5))
    s = int(base.group(6))
    if (
        y < 1
        or not 1 <= mo <= 12
        or not 1 <= d <= 31
        or h > 23
        or mi > 59
        or s > 59
    ):
        return fail("CORE-TIME-001", "时间字段越界: %s" % iso)
    off = 0
    if tz and tz != "Z":
        sign = tz[0]
        oh = int(tz[1:3])
        om = int(tz[4:6])
        off = oh * 3600 + om * 60
        if sign == "+":
            off = -off   # UTC = 墙钟 - 偏移
    days = _days_from_civil(y, mo, d)
    epoch = days * 86400 + h * 3600 + mi * 60 + s + off
    emit_event("INFO", "core.time", "-", "时间已转换: %s → %d" % (iso, epoch))
    if args.json:
        return out_json(True, "CORE-TIME-000", '{"epoch":%d}' % epoch, "core.time")
    print("epoch=%d" % epoch)
    return 0


def time_humanize(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    secs = args.positional[0] if args.positional else ""
    if not secs.isdigit():
        # 契约仅声明成功返回；非法输入按参数错误裸退 1（errors.yaml exit 1 = 参数/运行错误）
        print("time_humanize: 非法秒数: %s" % secs, file=sys.stderr)
        return 1
    n = int(secs)
    d, rem = divmod(n, 86400)
    h, rem2 = divmod(rem, 3600)
    mi, s = divmod(rem2, 60)
    out = ""
    if d:
        out += "%d天" % d
    if h:
        out += "%d小时" % h
    if mi:
        out += "%d分钟" % mi
    if s:
        out += "%d秒" % s
    if not out:
        out = "0秒"
    emit_event("INFO", "core.time", "-", "时长换算: %s → %s" % (secs, out))
    if args.json:
        return out_json(
            True,
            "CORE-TIME-000",
            '{"human":"%s","seconds":%d}' % (json_escape(out), n),
            "core.time",
        )
    print("human=%s" % out)
    return 0


def _ver_core(value: str):
    core = value
    if core.startswith("v"):
        core = core[1:]
    core = core.split("-")[0]
    if not re.fullmatch(r"[0-9]+(\.[0-9]+)*", core):
        return None, fail("CORE-VER-001", "版本号格式非法: %s" % value)
    return core, 0


def _ver_cmp(a: str, b: str) -> int:
    a = re.sub(r"\.0+$", "", a) or "0"
    b = re.sub(r"\.0+$", "", b) or "0"
    sa, sb = a.split("."), b.split(".")
    for i in range(max(len(sa), len(sb))):
        ca = int(sa[i]) if i < len(sa) else None
        cb = int(sb[i]) if i < len(sb) else None
        if ca is not None and cb is not None:
            if ca < cb:
                return -1
            if ca > cb:
                return 1
            continue
        break
    if len(a) < len(b):
        return -1
    if len(a) > len(b):
        return 1
    return 0


def ver_compare(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if len(args.positional) < 2:
        return fail("CORE-VER-001", "缺少版本参数")
    a, b = args.positional[0], args.positional[1]
    ca, rc = _ver_core(a)
    if rc != 0:
        return rc
    cb, rc = _ver_core(b)
    if rc != 0:
        return rc
    result = _ver_cmp(ca, cb)
    emit_event("INFO", "core.version", "-", "版本比较: %s vs %s → %d" % (a, b, result))
    if args.json:
        return out_json(True, "CORE-VER-000", '{"compare":%d}' % result, "core.version")
    print("compare=%d" % result)
    return 0


def ver_parse(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if not args.positional:
        return fail("CORE-VER-001", "缺少版本参数")
    value = args.positional[0]
    core, rc = _ver_core(value)
    if rc != 0:
        return rc
    emit_event("INFO", "core.version", "-", "版本解析: %s → %s" % (value, core))
    if args.json:
        return out_json(True, "CORE-VER-000", '{"version":"%s"}' % core, "core.version")
    print("version=%s" % core)
    return 0


# ── 横切：确认闸门 / lock / env / net（步骤 4）────────────────────
def confirm_or_exit(argv):
    global CORE_JSON_MODE
    yes = "--yes" in argv
    cleaned = [a for a in argv if a != "--yes"]
    args = Args(cleaned)
    CORE_JSON_MODE = args.json
    prompt = args.positional[0] if args.positional else ""
    if not prompt:
        print("confirm_or_exit: 确认提示缺失", file=sys.stderr)
        return 1
    if yes:
        emit_event("INFO", "core.confirm", "-", "已确认(显式): %s" % prompt)
        if args.json:
            return out_json(True, "CONF-000", '{"confirmed":true}', "core.confirm")
        print("confirmed=true")
        return 0
    if sys.stdin.isatty():
        sys.stderr.write("%s [y/N] " % prompt)
        sys.stderr.flush()
        ans = ""
        try:
            with open("/dev/tty") as fh:
                ans = fh.readline().strip()
        except OSError:
            ans = ""
        if ans in ("y", "Y", "yes", "YES", "Yes"):
            emit_event("INFO", "core.confirm", "-", "已确认(交互): %s" % prompt)
            if args.json:
                return out_json(True, "CONF-000", '{"confirmed":true}', "core.confirm")
            print("confirmed=true")
            return 0
        return fail("DEPLOY-USR-001", "用户中止: %s" % prompt)
    return fail("CONF-001", "非交互模式需要确认: %s（--yes 跳过）" % prompt)


def lock_acquire(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    name = args.positional[0] if args.positional else ""
    if not name:
        print("lock_acquire: 锁名缺失", file=sys.stderr)
        return 1
    lock_dir = os.path.join(STATE, "locks")
    try:
        os.makedirs(lock_dir, exist_ok=True)
    except OSError:
        return fail("CORE-FS-001", "锁目录不可创建: %s" % lock_dir)
    lock = os.path.join(lock_dir, name)
    try:
        os.mkdir(lock)   # 原子 mkdir：已存在即冲突
    except OSError:
        return fail("CORE-LOCK-001", "获取锁失败，已有同名操作在执行: %s" % name)
    try:
        with open(os.path.join(lock, "pid"), "w", encoding="utf-8") as fh:
            fh.write("%d\n" % os.getpid())
    except OSError:
        pass
    emit_event("INFO", "core.lock", "-", "锁已获取: %s（pid=%d）" % (name, os.getpid()))
    if args.json:
        return out_json(True, "CORE-LOCK-000", '{"name":"%s"}' % json_escape(name), "core.lock")
    print("name=%s" % name)
    return 0


def lock_release(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    name = args.positional[0] if args.positional else ""
    if not name:
        print("lock_release: 锁名缺失", file=sys.stderr)
        return 1
    lock = os.path.join(STATE, "locks", name)
    if os.path.isdir(lock):
        shutil.rmtree(lock, ignore_errors=True)
    emit_event("INFO", "core.lock", "-", "锁已释放或本不存在: %s" % name)
    if args.json:
        return out_json(True, "CORE-LOCK-000", '{"name":"%s"}' % json_escape(name), "core.lock")
    print("name=%s" % name)
    return 0


def env_require(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    root = args.flag("deploy-root")
    if not root:
        root = os.environ.get("DEPLOY_ROOT", "")
    if not root:
        return fail("CORE-ENV-001", "部署根未设置（--deploy-root 或环境变量 DEPLOY_ROOT）")
    if not os.path.isdir(root):
        return fail("CORE-ENV-001", "部署根不存在或非目录: %s" % root)
    probe = os.path.join(root, ".core-env-probe.%d" % os.getpid())
    try:
        fh = open(probe, "x")
        fh.close()
    except OSError:
        return fail("CORE-ENV-001", "部署根不可写: %s" % root)
    try:
        os.remove(probe)
    except OSError:
        pass
    emit_event("INFO", "core.env", "-", "部署根可用: %s" % root)
    if args.json:
        return out_json(
            True,
            "CORE-ENV-000",
            '{"deploy_root":"%s"}' % json_escape(root),
            "core.env",
        )
    print("deploy_root=%s" % root)
    return 0


def net_check(argv):
    global CORE_JSON_MODE
    args = Args(argv)
    CORE_JSON_MODE = args.json
    if len(args.positional) < 2:
        return fail("CORE-NET-001", "目标参数缺失")
    host, port = args.positional[0], args.positional[1]
    timeout = args.flag("timeout-s", "2")
    rc = util_probe_tcp([host, port, "--timeout-s", timeout])
    if rc == 0:
        emit_event("INFO", "core.net", "-", "目标可达: %s:%s" % (host, port))
        if args.json:
            return out_json(
                True,
                "CORE-NET-000",
                '{"host":"%s","port":%s,"reachable":true}' % (json_escape(host), port),
                "core.net",
            )
        print("host=%s" % host)
        print("port=%s" % port)
        print("reachable=true")
        return 0
    # 语义层：不通/超时（含 CORE-UTIL-002）归并 CORE-NET-001
    return fail("CORE-NET-001", "目标不可达: %s:%s" % (host, port))


# ── 分发 ─────────────────────────────────────────────────────────
FUNCTIONS = {
    "evt_emit": evt_emit,
    "evt_set_trace": evt_set_trace,
    "evt_capture_begin": evt_capture_begin,
    "evt_capture_end": evt_capture_end,
    "log_info": log_info,
    "log_warn": log_warn,
    "log_error": log_error,
    "log_debug": log_debug,
    "rpt_init": rpt_init,
    "rpt_item": rpt_item,
    "rpt_finish": rpt_finish,
    "rpt_write": rpt_write,
    "rpt_render_md": rpt_render_md,
    "fs_write_atomic": fs_write_atomic,
    "fs_ensure_dir": fs_ensure_dir,
    "fs_chown_recursive": fs_chown_recursive,
    "fs_check_secure": fs_check_secure,
    "fs_temp_cleanup": fs_temp_cleanup,
    "util_probe_tcp": util_probe_tcp,
    "util_disk_free": util_disk_free,
    "util_rand": util_rand,
    "util_sanitize": util_sanitize,
    "util_retry": util_retry,
    "time_now_iso": time_now_iso,
    "time_to_epoch": time_to_epoch,
    "time_humanize": time_humanize,
    "ver_compare": ver_compare,
    "ver_parse": ver_parse,
    "token_get": token_get,
    "token_set": token_set,
    "token_validate": token_validate,
    "token_mask": token_mask,
    "token_delete": token_delete,
    "confirm_or_exit": confirm_or_exit,
    "lock_acquire": lock_acquire,
    "lock_release": lock_release,
    "env_require": env_require,
    "net_check": net_check,
}


def main() -> int:
    if len(sys.argv) < 2:
        print("用法: core.py <function> [args...]", file=sys.stderr)
        return 1
    os.environ["CORE_CALL_START_MS"] = str(now_ms())
    state_ready()
    func = sys.argv[1]
    handler = FUNCTIONS.get(func)
    if handler is None:
        print("未知函数: %s" % func, file=sys.stderr)
        return 127
    return handler(sys.argv[2:]) or 0


if __name__ == "__main__":
    sys.exit(main())
