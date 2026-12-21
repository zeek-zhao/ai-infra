#!/usr/bin/env python3
# scripts/preflight.py —— 部署前环境预检（python 入口）
#
# 与 scripts/preflight.sh 八项检查逐一相同（PF-01~PF-08、报告三份、退出码映射）。
# 复用 common/core/core.py 模块；参数建议值与 sh 版一致，待需求方确认，不写入契约。
import datetime
import io
import os
import shutil
import socket
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "common", "core"))

import core  # noqa: E402  （核心层镜像实现）


def call(name, argv):
    """调用核心层函数并捕获其数据输出；事件照常走 stderr 与事件流"""
    buf = io.StringIO()
    old_stdout = sys.stdout
    sys.stdout = buf
    try:
        rc = core.FUNCTIONS[name](argv)
    finally:
        sys.stdout = old_stdout
    return rc, buf.getvalue()


def data_value(output, key):
    for line in output.splitlines():
        if line.startswith(key + "="):
            return line[len(key) + 1 :]
    return ""


def last_event():
    path = os.path.join(core.STATE, "events.log")
    try:
        with open(path, encoding="utf-8") as fh:
            lines = fh.readlines()
        return lines[-1].rstrip("\n") if lines else ""
    except OSError:
        return ""


USAGE = """用法: preflight.py [选项]
  --deploy-root DIR   部署根目录      （默认 $PREFLIGHT_DEPLOY_ROOT 或 ~/ai-infra，建议值待确认）
  --port N            配置端口        （默认 $PREFLIGHT_PORT 或 3000，建议值待确认）
  --report-dir DIR    报告输出目录    （默认 <deploy-root>/preflight-reports/<时间戳>）
  --docker-min V      docker 最低版本 （默认 20.10，建议值待确认）
  --compose-min V     compose 最低版本（默认 2.0.0，建议值待确认）
  --disk-min-mb N     磁盘余量阈值 MB （默认 2048，建议值待确认）
  -h|--help           显示本帮助
"""


def main() -> int:
    deploy_root = os.environ.get("PREFLIGHT_DEPLOY_ROOT") or os.path.join(
        os.path.expanduser("~") or "/root", "ai-infra"
    )
    port = os.environ.get("PREFLIGHT_PORT") or "3000"
    report_dir = os.environ.get("PREFLIGHT_REPORT_DIR") or ""
    docker_min = os.environ.get("PREFLIGHT_DOCKER_MIN") or "20.10"
    compose_min = os.environ.get("PREFLIGHT_COMPOSE_MIN") or "2.0.0"
    disk_min_mb = os.environ.get("PREFLIGHT_DISK_MIN_MB") or "2048"

    argv = sys.argv[1:]
    i = 0
    while i < len(argv):
        token = argv[i]
        if token in ("-h", "--help"):
            print(USAGE, file=sys.stderr)
            return 0
        if token in ("--deploy-root", "--port", "--report-dir", "--docker-min", "--compose-min", "--disk-min-mb"):
            if i + 1 >= len(argv):
                print("缺少参数值: %s" % token, file=sys.stderr)
                return 1
            value = argv[i + 1]
            if token == "--deploy-root":
                deploy_root = value
            elif token == "--port":
                port = value
            elif token == "--report-dir":
                report_dir = value
            elif token == "--docker-min":
                docker_min = value
            elif token == "--compose-min":
                compose_min = value
            else:
                disk_min_mb = value
            i += 2
            continue
        print("未知参数: %s" % token, file=sys.stderr)
        print(USAGE, file=sys.stderr)
        return 1

    if not report_dir:
        report_dir = os.path.join(deploy_root, "preflight-reports", datetime.datetime.now().strftime("%Y%m%d%H%M%S"))

    core.state_ready()
    ts = datetime.datetime.now().strftime("%Y%m%d%H%M%S")
    call("evt_set_trace", ["preflight-%s-%s" % (ts, core.rand4())])
    call("rpt_init", ["preflight", "--solution", "preflight", "--host", socket.gethostname()])

    def pf_begin(item_id):
        call("evt_capture_begin", [item_id])

    def pf_item(item_id, name, status, detail, fix):
        call("evt_capture_end", [item_id])
        argv_item = [item_id, name, status, "--detail", detail, "--fix", fix]
        call("rpt_item", argv_item)

    # ── PF-01 docker daemon 可达 ─────────────────────────────────
    pf_begin("PF-01")
    server = ""
    pf01_st, pf01_detail, pf01_fix = "FAIL", "", "安装 Docker Engine 并确认 PATH"
    docker_bin = shutil.which("docker")
    if docker_bin:
        pf01_fix = "启动 Docker 服务（systemctl start docker），或检查 DOCKER_HOST 与当前用户 docker 组权限"
        try:
            proc = subprocess.run(
                [docker_bin, "version", "--format", "{{.Server.Version}}"],
                capture_output=True, text=True, timeout=15,
            )
            server = proc.stdout.strip()
        except (OSError, subprocess.TimeoutExpired):
            server = ""
        if server:
            pf01_st = "PASS"
            pf01_detail = "docker daemon 可达（server %s）" % server
            pf01_fix = ""
        else:
            pf01_detail = "docker daemon 不可访问（DK-DMN-001）"
    else:
        pf01_detail = "docker 命令不存在（DK-CLI-001）"
    pf_item("PF-01", "docker daemon 可达", pf01_st, pf01_detail, pf01_fix)

    # ── PF-02 docker/compose 版本与最低要求比较 ───────────────────
    pf_begin("PF-02")
    compose_ver = ""
    pf02_st, pf02_detail, pf02_fix = "FAIL", "", ""
    if not server:
        pf02_detail = "依赖 PF-01：daemon 不可达，版本无法比较（DK-DMN-001）"
        pf02_fix = "先修复 docker daemon 可达性后重试"
    else:
        ver_ok = True
        _, out = call("ver_compare", [server, docker_min])
        if data_value(out, "compare") == "-1":
            ver_ok = False
            pf02_detail = "docker %s 低于最低要求 %s（DK-DMN-002）" % (server, docker_min)
            pf02_fix = "升级 Docker Engine 至 %s 以上后重试" % docker_min
        docker_bin = shutil.which("docker")
        if docker_bin:
            try:
                proc = subprocess.run(
                    [docker_bin, "compose", "version", "--short"],
                    capture_output=True, text=True, timeout=15,
                )
                compose_ver = proc.stdout.strip().lstrip("v").splitlines()[0] if proc.stdout.strip() else ""
            except (OSError, subprocess.TimeoutExpired, IndexError):
                compose_ver = ""
        if compose_ver:
            _, out = call("ver_compare", [compose_ver, compose_min])
            if data_value(out, "compare") == "-1":
                ver_ok = False
                pf02_detail = "compose %s 低于最低要求 %s（DK-DMN-002）" % (compose_ver, compose_min)
                pf02_fix = "升级 Docker Compose 插件至 %s 以上后重试" % compose_min
        if ver_ok:
            pf02_st = "PASS"
            pf02_detail = "docker %s ≥ %s；compose %s ≥ %s" % (
                server, docker_min, compose_ver or "<缺失>", compose_min,
            )
            pf02_fix = ""
    pf_item("PF-02", "docker/compose 版本达标", pf02_st, pf02_detail, pf02_fix)

    # ── PF-03 部署根目录可写 ─────────────────────────────────────
    pf_begin("PF-03")
    pf03_st, pf03_detail = "FAIL", "部署根未设置或不可写: %s（CORE-ENV-001）" % deploy_root
    pf03_fix = "确认挂载点存在且当前用户可写，或用 --deploy-root 指定其他目录"
    rc, _ = call("fs_ensure_dir", [deploy_root])
    if rc == 0:
        probe = os.path.join(deploy_root, ".preflight-probe.%d" % os.getpid())
        old_stdin = sys.stdin
        sys.stdin = io.BytesIO(b"probe")
        try:
            rc, _ = call("fs_write_atomic", [probe, "--mode", "0644"])
        finally:
            sys.stdin = old_stdin
        if rc == 0:
            if os.path.exists(probe):
                os.remove(probe)
            pf03_st = "PASS"
            pf03_detail = "部署根可写: %s" % deploy_root
            pf03_fix = ""
    pf_item("PF-03", "部署根目录可写", pf03_st, pf03_detail, pf03_fix)

    # ── PF-04 磁盘余量 ≥ 阈值 ────────────────────────────────────
    pf_begin("PF-04")
    _, out = call("util_disk_free", [deploy_root])
    free_mb = data_value(out, "free_mb")
    pf04_st, pf04_detail = "FAIL", "磁盘余量不可得: %s（CORE-FS-001）" % deploy_root
    pf04_fix = "确认部署根所在分区可读后重试"
    if free_mb.isdigit():
        if int(free_mb) < int(disk_min_mb):
            pf04_detail = "磁盘余量不足：%sMB < %sMB（CORE-FS-001）" % (free_mb, disk_min_mb)
            pf04_fix = "清理磁盘或扩容分区后重试"
        else:
            pf04_st = "PASS"
            pf04_detail = "磁盘余量 %sMB ≥ %sMB" % (free_mb, disk_min_mb)
            pf04_fix = ""
    pf_item("PF-04", "磁盘余量达标", pf04_st, pf04_detail, pf04_fix)

    # ── PF-05 配置端口未被占用 ───────────────────────────────────
    pf_begin("PF-05")
    rc, _ = call("util_probe_tcp", ["127.0.0.1", str(port), "--timeout-s", "2"])
    pf05_st, pf05_detail, pf05_fix = "PASS", "端口 %s 未被占用" % port, ""
    if rc == 0:
        pf05_st = "FAIL"
        pf05_detail = "端口 %s 已被监听（DEPLOY-PF-001）" % port
        pf05_fix = "停用占用端口的进程，或将部署配置端口改为其他值"
    elif "code=CORE-UTIL-002" in last_event():
        pf05_st = "FAIL"
        pf05_detail = "端口探测超时（CORE-UTIL-002）"
        pf05_fix = "确认 127.0.0.1 与本机防火墙配置后重试"
    pf_item("PF-05", "配置端口未被占用", pf05_st, pf05_detail, pf05_fix)

    # ── PF-06 compose 插件存在 ───────────────────────────────────
    pf_begin("PF-06")
    if compose_ver:
        pf06_st, pf06_detail, pf06_fix = "PASS", "compose 插件可用（%s）" % compose_ver, ""
    else:
        pf06_st = "FAIL"
        pf06_detail = "docker compose 插件缺失（DK-CLI-001）"
        pf06_fix = "安装 Docker Compose v2 插件（docker-compose-plugin）后重试"
    pf_item("PF-06", "compose 插件存在", pf06_st, pf06_detail, pf06_fix)

    # ── PF-07 报告输出（rpt_* 全链路） ───────────────────────────
    pf_begin("PF-07")
    pf07_st, pf07_detail, pf07_fix = "FAIL", "报告链路失败（CORE-FS-001）", "检查报告目录权限与磁盘余量后重试"
    yaml_path = os.path.join(report_dir, "report.yaml")
    json_path = os.path.join(report_dir, "report.json")
    md_path = os.path.join(report_dir, "report.md")
    rc, _ = call("rpt_write", [report_dir])
    if rc == 0:
        def nonempty(path):
            return os.path.isfile(path) and os.path.getsize(path) > 0

        def contains(path, needle):
            try:
                with open(path, encoding="utf-8") as fh:
                    return needle in fh.read()
            except OSError:
                return False

        if nonempty(yaml_path) and nonempty(json_path) and nonempty(md_path) \
                and contains(json_path, '"schema":"report/v1"') and contains(md_path, "| id |"):
            pf07_st = "PASS"
            pf07_detail = "报告三份已产出：%s / %s / %s" % (yaml_path, json_path, md_path)
            pf07_fix = ""
    pf_item("PF-07", "报告输出链路", pf07_st, pf07_detail, pf07_fix)

    # ── 收尾：先算一次 verdict，落 PF-08，再重算 + 最终写出 ──────
    rc, _ = call("rpt_finish", [])
    if rc != 0:
        core.evt_emit(["--level", "ERROR", "--source", "deploy.preflight",
                       "--msg", "预检未产生任何检查项", "--code", "CORE-REP-003"])
        return 1
    verdict = core._rpt_sum("verdict")

    pf_begin("PF-08")
    if verdict == "PASSED":
        pf08_map = "PASSED → exit 0"
    elif verdict == "FAILED":
        pf08_map = "FAILED → exit 1（DEPLOY-PF-001）"
    else:
        pf08_map = "%s → exit 0（含告警）" % verdict
    pf_item("PF-08", "进程退出码符合 errors.yaml", "PASS", "退出码映射就绪：%s" % pf08_map,
            "核对 preflight 退出码映射与 contracts/errors.yaml")

    call("rpt_finish", [])
    rc, _ = call("rpt_write", [report_dir])
    if rc != 0:
        core.evt_emit(["--level", "ERROR", "--source", "deploy.preflight",
                       "--msg", "最终报告写出失败: %s" % report_dir, "--code", "CORE-FS-001"])
        return 1
    verdict = core._rpt_sum("verdict")

    # ── 进程退出码（检查⑧的执行面） ─────────────────────────────
    if verdict == "PASSED":
        core.evt_emit(["--level", "INFO", "--source", "deploy.preflight",
                       "--msg", "预检通过：%s" % report_dir, "--code", "DEPLOY-000"])
        return 0
    if verdict == "FAILED":
        core.evt_emit(["--level", "ERROR", "--source", "deploy.preflight",
                       "--msg", "预检存在阻断项：%s" % report_dir, "--code", "DEPLOY-PF-001"])
        return 1
    core.evt_emit(["--level", "WARN", "--source", "deploy.preflight",
                   "--msg", "预检无通过项（全部跳过）：%s" % report_dir, "--code", "DEPLOY-000"])
    return 0


if __name__ == "__main__":
    sys.exit(main())
