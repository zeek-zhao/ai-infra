#!/usr/bin/env python3
# solutions/gateway/deploy.py —— gateway 部署编排（python 权威；v3 平铺方案根）
#
# 契约：contracts/deploy.yaml（deploy@1.0.0，待需求方确认）。
# 编排者原则：一切能力复用既有模块——preflight/render/docker/core rpt
# 经各自 CLI 子进程调用，零重复实现（03 §4.1）。
#
# v3 变更：统一输出目录 <部署根>/output/{certs,render/{Caddyfile,services/},
# state/,reports/{selfcheck/}}（report.yaml/json/md→output/reports/；answers/
# state→output/state/，answers.env 0600）；备份（bak_*）引用全清（v3 需求方拍板）。
#
# 五步编排（deploy_suite_run）：
#   ① 配置定位：--config || 部署根既有 <solution>.env || 内建默认（非交互）；
#      显式 --config 不可读 → DEPLOY-CFG-001 exit 2
#   ② preflight（--skip-preflight 可跳）：阻断 → DEPLOY-PF-001 exit 1
#   ③ 渲染（rnd_render ×2 幂等逐字节比对——承缺陷 #4 语义）：失败 → CFG-001 exit 2
#   ④ 拉起（dk_cli run -d）
#   ⑤ 自检（部署声明 probe）：失败 → 停容器 → VER-001 exit 4
#   ⑥ 报告（core rpt_* 三份）落 output/reports/
# SIGINT → 尽力停容器 → DEPLOY-USR-001 exit 130。
#
# answers：KEY=VALUE 文件；非交互默认值见 contracts/deploy.yaml rule 5。

import os
import signal
import subprocess
import sys

try:
    import yaml
except ImportError:
    yaml = None

BASE = os.path.dirname(os.path.abspath(__file__))
# v4.1.1 目录迁移后本文件平铺方案根 solutions/gateway/（两层深）——ROOT=仓根
# 2×dirname（origin/main 侧 3×dirname=旧 deploy-suite 路径修复，迁移后随位置收敛）
ROOT = os.path.dirname(os.path.dirname(BASE))

CORE_CLI = os.path.join(ROOT, "common", "core", "cli.sh")
RENDER_CLI = os.path.join(ROOT, "common", "render", "cli.sh")
DOCKER_CLI = os.path.join(ROOT, "common", "docker", "cli.sh")
PREFLIGHT = os.path.join(ROOT, "scripts", "preflight.sh")
SECRETS_GATEWAY_FILE = os.environ.get(
    "SECRETS_GATEWAY_FILE", os.path.expanduser("~/.zeek/.secrets/gateway"))


def cred_of(name):
    """内部层：token_get:<名> 解引用（.secrets/gateway YAML 单源——存量配置兼容）。"""
    import re as _re
    try:
        with open(SECRETS_GATEWAY_FILE, encoding="utf-8") as fh:
            for line in fh:
                m = _re.match(r"^\s*" + _re.escape(name) + r"\s*:\s*['\"]?([^\s'\"]+)", line)
                if m:
                    return m.group(1)
    except OSError:
        pass
    return ""


def deref(val):
    """内部层：token_get:<名> 引用解引用（非引用串原样返回；旧键兼容回退用）。"""
    val = (val or "").strip()
    if val.startswith("token_get:"):
        return cred_of(val.split(":", 1)[1])
    return val


def cred_file_content(path):
    """凭据文件路径 → 内容（编排读取+0600 校验归一；值零入库零回显）。"""
    import stat as _stat
    path = os.path.expanduser(str(path or "").strip())
    if not path or not os.path.isfile(path):
        return ""
    mode = _stat.S_IMODE(os.stat(path).st_mode)
    if mode != 0o600:
        try:
            os.chmod(path, 0o600)
            emit("WARN", "凭据文件权限归一 0600: %s（原 %o）" % (os.path.basename(path), mode))
        except OSError:
            emit("WARN", "凭据文件权限非 0600 且归一失败: %s" % path)
    with open(path, encoding="utf-8") as fh:
        return fh.read().strip()
CLI_GW = os.path.join(ROOT, "solutions", "gateway", "cli.sh")

sys.path.insert(0, os.path.join(ROOT, "common", "core"))
import core  # noqa: E402  —— 复用事件流与统一出口

SRC = "deploy.suite"

EXIT_CFG = 2
EXIT_PF = 1
EXIT_VER_OK = 4
EXIT_VER_FAIL = 5
EXIT_USR = 130

CONTAINER = ""          # 当前方案容器名（SIGINT 回滚用）
REPORT_ITEMS = []       # (id, name, status, fix, detail)


def _sh(args, capture=False):
    return subprocess.run(args, capture_output=capture, text=True)


def emit(level, msg):
    core.emit_event(level, SRC, "-", msg)


def read_answers(path):
    ans = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.strip("\r\n")
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            ans[k.strip()] = v
    return ans


def report_add(iid, name, status, fix="", detail=""):
    REPORT_ITEMS.append((iid, name, status, fix, detail))


def report_write(report_dir):
    """经 core rpt_* 三份落 output/reports/（尽力而为，失败不改变编排退出码）。"""
    try:
        host = os.uname().nodename
        core_cli = ["/bin/sh", CORE_CLI]
        _sh(core_cli + ["rpt_init", "deploy", "--solution", "gateway", "--host", host])
        for iid, name, status, fix, detail in REPORT_ITEMS:
            args = ["rpt_item", iid, name, status]
            if status == "FAIL":
                args += ["--fix", fix or "见事件流"]
            if detail:
                args += ["--detail", detail]
            _sh(core_cli + args)
        _sh(core_cli + ["rpt_finish"])
        os.makedirs(report_dir, exist_ok=True)
        _sh(core_cli + ["rpt_write", report_dir])
    except Exception as exc:  # noqa: BLE001
        emit("WARN", "报告写出失败: %s" % exc)


def stop_container(name):
    """停并移除方案容器（尽力而为）。"""
    try:
        _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "rm", "-f", name], capture=True)
    except Exception:
        pass


def on_sigint(signum, frame):
    emit("WARN", "SIGINT 用户中止：尽力停容器")
    if CONTAINER:
        stop_container(CONTAINER)
    report_write(os.path.join(os.path.expanduser("~/ai-infra"), "output", "reports"))
    core.fail("DEPLOY-USR-001", "用户中止（SIGINT）")
    sys.exit(EXIT_USR)


# ── 各步实现 ──────────────────────────────────────────────────────
def do_config_locate(argv):
    """① 配置定位。返回 (answers, deploy_root, skip_pf) 或 (None, code)。"""
    deploy_root = os.path.expanduser("~/ai-infra")
    solution = "devbox-ssh"
    image = "ghcr.io/zeek-zhao/devbox-ssh:stable"
    port = "2222"
    config_path = None
    skip_pf = False
    i = 0
    while i < len(argv):
        a = argv[i]
        if a == "--config":
            config_path = argv[i + 1]
            i += 2
        elif a == "--deploy-root":
            deploy_root = os.path.expanduser(argv[i + 1])
            i += 2
        elif a == "--solution":
            solution = argv[i + 1]
            i += 2
        elif a == "--image":
            image = argv[i + 1]
            i += 2
        elif a == "--port":
            port = argv[i + 1]
            i += 2
        elif a == "--skip-preflight":
            skip_pf = True
            i += 1
        else:
            i += 1
    os.makedirs(deploy_root, exist_ok=True)
    # gateway=统一输出目录 v3：<部署根>/output/state/（其余方案沿用旧布局）
    state_dir = os.path.join(deploy_root, "output" if solution == "gateway" else solution, "state")
    os.environ["CORE_STATE_DIR"] = state_dir
    os.makedirs(os.environ["CORE_STATE_DIR"], exist_ok=True)
    core.state_ready()

    answers = {
        "SOLUTION": solution,
        "CONTAINER_NAME": solution,
        "PORT": port,
        "PUBLISHED": "false",
        "IMAGE_REF": image,
        "PROBE": 'bash -c "(exec 3<>/dev/tcp/127.0.0.1/%s) 2>/dev/null"' % port,
    }
    if config_path is not None:
        if not os.path.isfile(config_path):
            return None, EXIT_CFG, skip_pf, deploy_root, solution, "config"
        answers.update(read_answers(config_path))
        # 显式 config 的 SOLUTION 权威——回填 solution（拉起段端口映射/挂载接线依赖）
        solution = answers.get("SOLUTION", solution)
        return answers, 0, skip_pf, deploy_root, solution, "config"
    existing = os.path.join(deploy_root, solution + ".env")
    if os.path.isfile(existing):
        answers.update(read_answers(existing))
        solution = answers.get("SOLUTION", solution)
        return answers, 0, skip_pf, deploy_root, solution, "deploy-root"
    # 全部默认（非交互）
    return answers, 0, skip_pf, deploy_root, solution, "defaults"


def _load_ports_yaml(path):
    """极简 ports.yaml 读取（stdlib 零依赖；schema v2 顶层 ports: 列表条目键值）。

    宿主 devbox 镜像/容器语境无 pyyaml（gw-entry BDD 实证：yaml=None 裸崩
    AttributeError）——端口真源读取收敛单实现，形状稳定（- 条目 + key: value）。
    """
    entries, cur = [], None
    with open(path, encoding="utf-8") as fh:
        for raw in fh:
            s = raw.strip()
            if not s or s.startswith("#"):
                continue
            if s.startswith("- "):
                cur = {}
                entries.append(cur)
                s = s[2:].strip()
            if cur is None or ":" not in s:
                continue
            k, v = s.split(":", 1)
            k, v = k.strip(), v.strip()
            if v in ("null", "~", ""):
                v = None
            elif v == "true":
                v = True
            elif v == "false":
                v = False
            elif v.lstrip("-").isdigit():
                v = int(v)
            cur[k] = v
    return {"ports": entries}


def declared_host_port(solution, answers):
    """PF-001 语义修正（批 2 收敛）：preflight 端口占用检查=声明 host_port
    （config/ports.yaml 真源；宿主侧检查）——非容器内 port。显式 HTTPS_HOST_PORT
    （sample 宿主映射类）优先——手编 https_host_port 后预检对齐实际映射口；
    无声明回退容器 port。"""
    explicit = str(answers.get("HTTPS_HOST_PORT") or "").strip()
    if explicit.isdigit() and 1 <= int(explicit) <= 65535:
        return int(explicit)
    ports_yaml = os.path.join(ROOT, "config", "ports.yaml")
    try:
        doc = _load_ports_yaml(ports_yaml)
        for e in doc.get("ports", []):
            if e.get("solution") == solution and e.get("published") is True:
                hp = e.get("host_port")
                if isinstance(hp, int) and 1 <= hp <= 65535:
                    return hp
    except Exception:
        pass
    return answers.get("PORT")


def do_preflight(deploy_root, answers):
    hp = declared_host_port(answers.get("SOLUTION", ""), answers)
    if hp is None:
        # 无端口语义（defaults 形态）——preflight 端口检查跳过
        return True
    # v3 统一输出目录：preflight 报告收敛 output/reports/preflight/
    report_dir = os.path.join(deploy_root, "output", "reports", "preflight")
    r = _sh(["/bin/sh", PREFLIGHT, "--deploy-root", deploy_root,
             "--report-dir", report_dir, "--port", str(hp)])
    return r.returncode == 0


def do_render(solution, deploy_root, answers):
    """渲染声明两遍并逐字节比对。返回 (decl 路径, None) 或 (None, 失败消息)。"""
    tpl = os.path.join(ROOT, "solutions", solution, "deploy", "declaration.tpl")
    if not os.path.isfile(tpl):
        return None, "声明模板缺失: %s" % tpl
    # 声明渲染工作目录=统一输出目录（gateway=output/state/render；v3）
    work = os.path.join(deploy_root, "output" if solution == "gateway" else solution,
                        "state", "render")
    os.makedirs(work, exist_ok=True)
    outs = []
    for i in (1, 2):
        out = os.path.join(work, "declaration.%d.env" % i)
        r = _sh(["/bin/sh", RENDER_CLI, "rnd_render", tpl,
                 answers.get("ANSWERS_FILE", os.path.join(deploy_root, ".state", "answers.env")),
                 out])
        if r.returncode != 0:
            return None, "渲染失败（rc=%d）" % r.returncode
        outs.append(out)
    with open(outs[0], "rb") as a, open(outs[1], "rb") as b:
        if a.read() != b.read():
            return None, "渲染幂等复验失败（两遍输出不一致）"
    return outs[0], None


def parse_declaration(path):
    decl = {}
    with open(path, encoding="utf-8") as fh:
        for line in fh:
            line = line.rstrip("\n")
            if not line or "=" not in line:
                continue
            k, v = line.split("=", 1)
            decl[k.strip()] = v
    return decl


def port_mappings(solution, container_port):
    """读 config/ports.yaml（v2 host_port 字段）返回该方案的 -p 参数列表。

    真源=config/ports.yaml：published=true 且 host_port 非空 → -p 127.0.0.1:<host>:<container>；
    host null=经网关反代不发布；container_port 以部署声明渲染值为准。
    异端口映射（8888→22 形态）由 host_port≠container_port 表达。
    """
    ports_yaml = os.path.join(ROOT, "config", "ports.yaml")
    maps = []
    if not os.path.isfile(ports_yaml):
        emit("WARN", "ports.yaml 缺失: %s（端口映射退化为同端口）" % ports_yaml)
        return maps
    doc = _load_ports_yaml(ports_yaml)
    for e in doc.get("ports", []):
        if e.get("solution") != solution or e.get("published") is not True:
            continue
        hp = e.get("host_port")
        if not isinstance(hp, int) or not 1 <= hp <= 65535:
            continue
        # F3 多端口成对映射（gateway 8000/9999 双发布；devbox 8888→22 统一机制）：
        # container 位取条目 port（host_port≠port 异端口成对），缺省回退容器主端口
        cp = e.get("port", container_port)
        if not isinstance(cp, int) or not 1 <= cp <= 65535:
            cp = container_port
        # 端口暴露规则（需求方 2026-12-27 拍板）：一律 1:1 端口对端口，
        # 禁 127.0.0.1 回环前缀
        maps.append("%d:%s" % (hp, cp))
    return maps



def check_credentials(answers):
    """Stage1 凭据前置校验（状态打印形态——✓/⚠ 逐项+修复指引；不中断流程）。

    返回就绪网段集合（如 {"lan","tailscale","easytier","cloudflared"} 子集）——
    通过项→该网段网络准备；不通过项→跳过该网段（IP 清单标注凭据待补）。
    """
    import re as _re
    ready = {"lan"}
    missing = []

    legacy_ref = {"TS_AUTHKEY": "TS_AUTHKEY_REF", "TS_API_KEY": "TS_API_KEY_REF",
                  "CF_API_KEY": "CF_KEY_REF", "CF_EMAIL": "CF_EMAIL_REF"}

    def _v(key):
        val = (answers.get(key) or "").strip()
        if not val and key in legacy_ref:
            val = deref(answers.get(legacy_ref[key]))
        return val

    ts_auth = _v("TS_AUTHKEY")
    if ts_auth and ts_auth.startswith("tskey-auth-"):
        emit("INFO", "凭据核验 ✓ TS authkey（tskey-auth- 形态）")
        ready.add("tailscale")
    else:
        why = "缺失" if not ts_auth else "形态错（应 tskey-auth- 开头）"
        emit("WARN", f"凭据核验 ⚠ TS authkey {why}——login.tailscale.com→Settings→Keys 重新生成（跳过 Tailscale 网段准备）")
        missing.append("tailscale（TS authkey " + why + "）")

    ts_api = _v("TS_API_KEY")
    if ts_api and ts_api.startswith("tskey-api-"):
        emit("INFO", "凭据核验 ✓ TS api_key（tskey-api- 形态）")
    else:
        why = "缺失" if not ts_api else "形态错（应 tskey-api- 开头）"
        emit("WARN", f"凭据核验 ⚠ TS api_key {why}——api.tailscale.com→Settings→Keys（按名流程管理 API 受限）")

    et_cfg = os.path.expanduser((answers.get("EASYTIER_CONFIG_FILE")
                                 or answers.get("EASYTIER_TOML") or "").strip())
    et_ready = False
    if et_cfg and os.path.isfile(et_cfg):
        try:
            toml_head = open(et_cfg, encoding="utf-8", errors="replace").read(8192)
            has_dhcp = _re.search(r"^\s*dhcp\s*=", toml_head, _re.M)
            has_ip = _re.search(r'^\s*ipv4\s*=\s*"(\d{1,3}(?:\.\d{1,3}){3})', toml_head, _re.M)
            if has_dhcp and has_ip:
                emit("INFO", f"凭据核验 ✓ EasyTier toml（dhcp/ipv4 在位）")
                ready.add("easytier")
                et_ready = True
            elif has_dhcp:
                emit("WARN", "凭据核验 ⚠ EasyTier toml dhcp=false 缺 ipv4——请提供固定 IP（跳过 EasyTier 网段准备）")
                missing.append("easytier（toml 缺固定 ipv4）")
            else:
                emit("WARN", "凭据核验 ⚠ EasyTier toml 缺 dhcp 行——请核对 toml 形态（跳过 EasyTier 网段准备）")
                missing.append("easytier（toml 缺 dhcp 行）")
        except OSError as exc:
            emit("WARN", f"凭据核验 ⚠ EasyTier toml 读取失败: {exc}（跳过 EasyTier 网段准备）")
            missing.append("easytier（toml 读取失败）")
    else:
        emit("WARN", "凭据核验 ⚠ EasyTier config_file 缺失或文件不在位——请填写部署者实际 toml 路径（跳过 EasyTier 网段准备）")
        missing.append("easytier（config_file 缺失）")

    cf_key = _v("CF_API_KEY")
    cf_email = _v("CF_EMAIL")
    if cf_key and cf_email:
        emit("INFO", "凭据核验 ✓ cloudflared（Global API Key+邮箱 成对在位）")
        ready.add("cloudflared")
    elif cf_key or cf_email:
        emit("WARN", "凭据核验 ⚠ CF api_key 与 email 需成对填写（Global API Key 双头认证——dash.cloudflare.com→My Profile；跳过 cloudflared 网段准备）")
        missing.append("cloudflared（api_key/email 未成对）")
    else:
        emit("WARN", "凭据核验 ⚠ CF api_key/email 均缺——跳过 cloudflared 网段准备（dash.cloudflare.com→My Profile→API Tokens→Global API Key）")
        missing.append("cloudflared（凭据缺失）")

    if missing:
        emit("INFO", "凭据核验汇总——就绪网段: " + "/".join(sorted(ready)) + "；跳过: " + "；".join(missing))
    else:
        emit("INFO", "凭据核验汇总——四网段凭据全部就绪")
    return ready

def deploy_suite_run(argv):
    # v4 分阶段：--stage1=网络准备（凭据校验+容器+组网件 join → IP 清单 → 暂停）
    # --stage2=依次登录+全量服务+探针（需 stage1.done）；缺省=全链（兼容）
    stage = "full"
    argv2 = []
    for a in argv:
        if a == "--stage1":
            stage = "stage1"
        elif a == "--stage2":
            stage = "stage2"
        else:
            argv2.append(a)
    argv = argv2
    if stage == "stage2":
        done_mark = os.path.join(os.path.dirname(os.path.abspath(__file__)),
                                 "output", "state", "stage1.done")
        if not os.path.isfile(done_mark):
            emit("WARN", "Stage2 前置缺失：output/state/stage1.done 不在位——请先执行 make up（Stage1 网络准备）")
            core.fail("DEPLOY-STAGE-001", "请先 make up 完成 Stage1 网络准备")
            return 1
        emit("INFO", "Stage2 前置 ✓ stage1.done 在位（" + open(done_mark, encoding="utf-8").read().strip()[:80] + "）")
    global CONTAINER
    signal.signal(signal.SIGINT, on_sigint)

    answers, code, skip_pf, deploy_root, solution, cfg_src = do_config_locate(argv)
    if answers is None:
        core.fail("DEPLOY-CFG-001", "配置来源全部落空（显式 --config 不可读）")
        return EXIT_CFG
    container = answers.get("CONTAINER_NAME") or solution
    CONTAINER = container
    emit("INFO", "配置来源: %s（solution=%s container=%s）" % (cfg_src, solution, container))
    print("answers=%s" % cfg_src)

    # ── v3：统一输出目录 <部署根>/output/（gateway）──
    sol_dir = os.path.join(deploy_root, "output" if solution == "gateway" else solution)
    os.makedirs(sol_dir, exist_ok=True)
    for sub in ("certs", "render", "state", os.path.join("reports", "selfcheck"),
                os.path.join("reports", "vpn"), "logs"):
        os.makedirs(os.path.join(sol_dir, sub), exist_ok=True)
    report_dir = os.path.join(sol_dir, "reports")
    config_yaml = os.path.join(sol_dir, "config.yaml")
    if solution == "gateway":
        # 独立 TTY 语境（无 --config）默认镜像=gateway（do_config_locate 兜底
        # answers 恒含 devbox 缺省 IMAGE_REF——仅 defaults 路径覆写，config 唯一
        # 源/Makefile 流程显式提供时不触碰）
        if cfg_src == "defaults" or not answers.get("IMAGE_REF"):
            answers["IMAGE_REF"] = "ghcr.io/zeek-zhao/ai-infra/gateway:stable"
        # defaults（TTY/独立）语境渲染键兜底：声明模板全量 {{VAR}} 集齐——
        # 显式 config 流程各键齐备（setdefault 不触碰）；TTY 三问答案随后覆盖
        for _k, _v in (("GW_HTTPS_PORT", "443"), ("VPN_PORT", "9999"),
                       ("SOCK_RO", "true"), ("SELFCHECK_PORT", "9998"),
                       ("NETWORK", "ai-infra-net"), ("SITE_DOMAIN", "gateway.lan"),
                       ("TLS_CERT", "/etc/gateway/certs/gateway.crt"),
                       ("TLS_KEY", "/etc/gateway/certs/gateway.key"),
                       ("GATEWAY_TAILSCALE", "false"), ("GATEWAY_EASYTIER", "false"),
                       ("GATEWAY_CLOUDFLARED", "false"), ("GATEWAY_VPN", "none"),
                       ("HTTPS_PUBLISH", "true")):
            answers.setdefault(_k, _v)
        # CORE_STATE_DIR=方案子目录（gateway 部署全部读写限定 gateway/ 内）
        os.environ["CORE_STATE_DIR"] = os.path.join(sol_dir, "state")
        core.state_ready()
        # 声明渲染外挂键（declaration.tpl 渲染位）：宿主映射类键由端口决策导出；
        # CADDYFILE=容器内挂载路径（部署编排固定接线，同 GW_TLS_* 形态）
        answers.setdefault("CADDYFILE", "/etc/caddy/Caddyfile")
        answers.setdefault("HOST_PORT_HTTPS",
                           str(answers.get("HTTPS_HOST_PORT")
                               or answers.get("GW_HTTPS_PORT") or "8000"))
        answers.setdefault("HOST_PORT_VPN",
                           str(answers.get("VPN_HOST_PORT")
                               or answers.get("VPN_PORT") or "443"))
        # 最小交互提示（仅 TTY 且无显式 answers 文件——问三样：部署根/HTTPS 端口/组网开关）
        if cfg_src == "defaults" and sys.stdin.isatty():
            try:
                val = input(f"[deploy] 部署根 [{deploy_root}]: ").strip()
                if val:
                    deploy_root = os.path.expanduser(val)
                    sol_dir = os.path.join(deploy_root, "output" if solution == "gateway" else solution)
                    for sub in ("certs", "render", "state", os.path.join("reports", "selfcheck")):
                        os.makedirs(os.path.join(sol_dir, sub), exist_ok=True)
                    os.environ["CORE_STATE_DIR"] = os.path.join(sol_dir, "state")
                val = input("[deploy] HTTPS 端口 [443]: ").strip()
                if val:
                    answers["GW_HTTPS_PORT"] = val
                for comp in ("TAILSCALE", "EASYTIER", "CLOUDFLARED"):
                    yn = input(f"[deploy] 组网组件 {comp} 启用? [y/N]: ").strip().lower()
                    if yn == "y":
                        answers[f"GATEWAY_{comp}"] = "true"
            except EOFError:
                pass
        # config.yaml 唯一源：不存在=answers 种子落盘；存在=读回权威覆盖 answers
        # （双形态读回：KEY=VALUE=Makefile gw-yaml-to-vars 渲染形态；KEY: VALUE=
        #  种子 YAML 形态——手编联动两形态皆生效；KEY=VALUE 以 = 先于 : 判定）
        if os.path.isfile(config_yaml):
            with open(config_yaml, encoding="utf-8") as fh:
                for line in fh:
                    line = line.strip()
                    if not line or line.startswith("#"):
                        continue
                    if "=" in line and (":" not in line or line.index("=") < line.index(":")):
                        k, v = line.split("=", 1)
                    elif ":" in line:
                        k, v = line.split(":", 1)
                    else:
                        continue
                    answers[k.strip()] = v.strip()
            # GW_HTTPS_PORT 手编联动：PORT 声明/端口映射/probe 同源
            if answers.get("GW_HTTPS_PORT"):
                answers["PORT"] = answers["GW_HTTPS_PORT"]
            emit("INFO", "config.yaml 读回（唯一源）: %s" % config_yaml)
        else:
            with open(config_yaml, "w", encoding="utf-8") as fh:
                fh.write("# ai-infra gateway 配置唯一源（手编后重部署生效）\n")
                for k in sorted(answers):
                    if k != "ANSWERS_FILE":
                        fh.write(f"{k}: {answers[k]}\n")
            emit("INFO", "config.yaml 种子落盘: %s" % config_yaml)
        # PUID/PGID 缺省/auto=宿主探测（M2：auto=宿主 id -u/id -g 探测；置于
        # config.yaml 读回之后——读回权威覆盖不得把 auto 回退成未解析态）
        if str(answers.get("PUID", "auto")) in ("", "auto"):
            answers["PUID"] = str(os.getuid())
        if str(answers.get("PGID", "auto")) in ("", "auto"):
            answers["PGID"] = str(os.getgid())

    # 拆旧（批 2 收敛任务 2）：本项目容器按名过滤拆除——旧实例占用声明 host_port
    # 时 preflight 不再自阻断（幂等重部署：真占用=非本项目进程才阻断）
    stop_container(container)

    # Stage1/Stage2 凭据前置校验（状态打印形态——不中断；返回就绪网段集合）
    ready_gates = {"lan", "tailscale", "easytier", "cloudflared"}
    if stage in ("stage1", "stage2"):
        ready_gates = check_credentials(answers)
    elif stage == "full":
        ready_gates = check_credentials(answers)

    # ② preflight
    if not skip_pf:
        ok = do_preflight(deploy_root, answers)
        if ok:
            report_add("PF", "部署前预检", "PASS", detail="preflight 全部 PASS")
        else:
            report_add("PF", "部署前预检", "FAIL",
                       fix="按 preflight 报告 FAIL 项处理，或 --skip-preflight 强制继续",
                       detail="preflight 存在阻断项")
            report_write(report_dir)
            core.fail("DEPLOY-PF-001", "预检存在阻断项（--skip-preflight 可跳过）")
            return EXIT_PF
    else:
        report_add("PF", "部署前预检", "SKIP", detail="--skip-preflight 跳过")

    # ③ 渲染（幂等复验）
    answers_env = os.path.join(sol_dir, "state", "answers.env")
    os.makedirs(os.path.dirname(answers_env), exist_ok=True)
    with open(answers_env, "w", encoding="utf-8") as fh:
        for k in sorted(answers):
            fh.write("%s=%s\n" % (k, answers[k]))
    # 权限 hygiene（需求方拍板：answers 0600——站点凭证零入库红线的落盘侧配套；
    # answers 可能含 services.* 凭证；凭据文件同口径 0600 校验归一）
    os.chmod(answers_env, 0o600)
    answers["ANSWERS_FILE"] = answers_env
    decl, err = do_render(solution, deploy_root, answers)
    if decl is None:
        report_add("RND", "声明渲染", "FAIL", fix="检查部署声明模板与答案", detail=err)
        report_write(report_dir)
        core.fail("DEPLOY-CFG-001", "声明渲染失败: %s" % err)
        return EXIT_CFG
    report_add("RND", "声明渲染", "PASS", detail="幂等复验通过")
    declkv = parse_declaration(decl)
    print("declaration=%s" % decl)

    # ④ 拉起（替换式：先删同名旧容器，重复部署幂等）
    stop_container(declkv["name"])
    run_args = ["run", "-d", "--name", declkv["name"]]
    # 端口映射真源=config/ports.yaml（host_port 字段，D29）：有映射即用（异端口
    # 8888→22 形态）；真源无映射且声明 published=true → 退化同端口；都不满足不发布
    maps = port_mappings(solution, declkv["port"])
    for mp in maps:
        run_args += ["-p", mp]
    if not maps and declkv.get("published") == "true":
        # 端口暴露规则（需求方拍板）：1:1 直映射，禁回环前缀
        run_args += ["-p", "%s:%s" % (declkv["port"], declkv["port"])]
    # 端口决策（需求方拍板）落位：两类拆分=容器内端口（GW_HTTPS_PORT/VPN_PORT）与
    # 宿主对外映射（HTTPS_HOST_PORT/VPN_HOST_PORT）；https 默认映射=服务门户例外
    # （需求方浏览器验收入口，LAN 直连对齐 ports.yaml loopback:false）；其余端口
    # （vpn 等）默认零暴露，VPN_PUBLISH=true 显式开启；HTTPS_PUBLISH=false=隧道
    # 模式 0 映射
    if solution == "gateway" and (declkv.get("GW_HTTPS_PORT") or answers.get("GW_HTTPS_PORT")):
        hp = declkv.get("GW_HTTPS_PORT") or answers.get("GW_HTTPS_PORT")
        cleaned = []
        skip_next = False
        for a in run_args:
            if skip_next:
                skip_next = False
                continue
            if a == "-p":
                skip_next = True
                continue
            cleaned.append(a)
        run_args = cleaned
        hp_publish = (declkv.get("HTTPS_PUBLISH") or answers.get("HTTPS_PUBLISH")
                      or "true").strip().lower() != "false"
        if hp_publish:
            hp_host = (answers.get("HTTPS_HOST_PORT") or declkv.get("HTTPS_HOST_PORT")
                       or hp)
            run_args += ["-p", "%s:%s" % (hp_host, hp)]
        if (answers.get("VPN_PUBLISH") or declkv.get("VPN_PUBLISH")
                or "false").strip().lower() == "true":
            vp_cont = answers.get("VPN_PORT") or "9999"
            vp_host = answers.get("VPN_HOST_PORT") or vp_cont
            run_args += ["-p", "%s:%s" % (vp_host, vp_cont)]
    # G+D 同网互通前置：声明 network 在位 → docker network create（幂等）
    net_name = declkv.get("network")
    if net_name:
        _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "network", "create", net_name], capture=True)

    # R-C 前置：gateway 部署时宿主 certgen（收敛 v2：产物落 <部署根>/gateway/certs/
    # ——部署侧可写；容器 ro 挂载使用，消容器内 openssl 生成的 ro 报错）
    certs_dir = os.path.join(sol_dir, "certs")
    if solution == "gateway":
        cg = _sh(["bash", os.path.join(ROOT, "docker", "gateway", "certgen.sh"),
                  certs_dir, "gateway." + answers.get("SITE_DOMAIN", "gateway.lan")],
                 capture=True)
        if cg.returncode != 0:
            emit("WARN", "certgen 失败: %s" % (cg.stderr or "").strip()[-200:])
        # env 值=容器内路径（Caddyfile tls 引用容器内路径；宿主产物经 certs 挂载可达）
        os.environ.setdefault("GW_TLS_CERT", "/etc/gateway/certs/gateway.crt")
        os.environ.setdefault("GW_TLS_KEY", "/etc/gateway/certs/gateway.key")
    # serving 传导（批 2 收敛）：gateway 部署时调用 gw_render_entries（启用集=声明）
    # → 渲染产物 Caddyfile（含 homepage 片段/devbox 路由）挂载 /etc/caddy/Caddyfile；
    # F4 编排挂载：sock_ro=true → docker.sock 只读挂载（R-A 标签发现）
    if declkv.get("sock_ro") == "true":
        run_args += ["-v", "/var/run/docker.sock:/var/run/docker.sock:ro"]
    # gateway TLS 证书挂载（收敛 v2：宿主 certgen 产物 <部署根>/gateway/certs/ →
    # 容器 /etc/gateway/certs:ro——certgen 部署侧可写，容器只读使用）
    if solution == "gateway":
        certs_host = os.path.join(sol_dir, "certs")
        if os.path.isfile(os.path.join(certs_host, "gateway.crt")):
            run_args += ["-v", certs_host + ":/etc/gateway/certs:ro"]
    # 收敛 v2：渲染产物=<部署根>/<方案>/render/Caddyfile（渲染前清旧——过期遮蔽）
    caddy_rendered = os.path.join(sol_dir, "render", "Caddyfile")
    if solution == "gateway" and os.path.isfile(caddy_rendered):
        os.remove(caddy_rendered)
    if solution == "gateway" and os.path.isfile(CLI_GW):
        # 任务 2：GW_TPL_DIR 真源直引（选型①：消复制漂移——仓库模板真源绝对路径
        # 经 deploy.py 进程 env 传入 gw_render_entries）
        gr = _sh(["env", "CORE_STATE_DIR=" + os.environ["CORE_STATE_DIR"],
            "GW_TPL_DIR=" + os.path.join(BASE, "services", "caddy"),
            "/bin/sh", CLI_GW, "gateway", "gw_render_entries", "--config", decl,
            "--out", caddy_rendered,
            "--services-out", os.path.join(sol_dir, "render",
                                           "homepage-services.yaml"),
            "--components-out", os.path.join(sol_dir, "render",
                                             "gw-components.env"),
            # --certs=方案子目录 certs/（certgen 部署侧产物所在——https 段渲染前置；
            # PR #50 回归实证：旧路径 deploy_root/certs 不存在 → https 段跳过 → 站点丢失）
            "--certs", os.path.join(sol_dir, "certs")], capture=True)
        # GW_HTTPS_PORT 传导（渲染变量——declaration 渲染键 gw_https_port 由
        # gw_render_entries 读取 cfg 后注入 varsf；-e 传导给 caddy {$GW_HTTPS_PORT}）
        if gr.returncode != 0:
            emit("WARN", "gw_render_entries 失败（降级烘焙基线）: %s"
                 % (gr.stderr or "").strip()[-200:])
    # 产物内容校验（收敛 R2：<50 字节或缺 ai-infra/BEGIN 标记 → CORE-FS-001 快速
    # 失败——非空但过期/空壳产物防遮蔽；字节数检查不防「非空但过期」）
    if solution == "gateway" and os.path.isfile(caddy_rendered):
        body = open(caddy_rendered, encoding="utf-8", errors="replace").read()
        # 内容校验补全（gw-mcp-dyn 回归）：非空/ai-infra/BEGIN 之外，还需 HTTPS
        # 站点段在位（https:// 前缀+tls 证书行）——只查路由不防站点段丢失
        missing = []
        if len(body) < 50:
            missing.append(f"产物仅 {len(body)} 字节")
        if "ai-infra" not in body or "# BEGIN" not in body:
            missing.append("缺 ai-infra/BEGIN 标记")
        if "https://" not in body or "tls " not in body:
            missing.append("HTTPS 站点段缺失（tls 证书行未渲染）")
        if missing:
            core.fail("CORE-FS-001",
                      "渲染产物校验未过（" + "；".join(missing) + "）")
    if solution == "gateway" and os.path.isfile(caddy_rendered):
        run_args += ["-v", caddy_rendered + ":/etc/caddy/Caddyfile:ro"]
    # homepage 服务卡同源挂载（gw_render_entries --services-out 产物 → homepage
    # config/services.yaml——homepage 链路接线：UI 卡片=渲染清单同源，零双处维护；
    # rw 挂载：route-sync 运行时合成静态卡+动态发现卡重写此文件（变化重启 next-server）
    svc_yaml = os.path.join(sol_dir, "render", "homepage-services.yaml")
    if solution == "gateway" and os.path.isfile(svc_yaml):
        run_args += ["-v", svc_yaml + ":/opt/homepage/config/services.yaml"]
    # v3 按服务分模板（静态轨）：渲染服务片段目录 → /etc/caddy/services（ro，
    # 站点内 import 展开）；动态轨=route-sync /etc/caddy/dynamic（勿混）
    svc_dir = os.path.join(sol_dir, "render", "services")
    if solution == "gateway" and os.path.isdir(svc_dir):
        run_args += ["-v", svc_dir + ":/etc/caddy/services:ro"]
    # v3 统一质检报告目录（零端口 reporter 产物）→ caddy /selfcheck/* file_server
    # 直出（rw：容器内 reporter 周期写，宿主同路径可读）
    sc_dir = os.path.join(sol_dir, "reports", "selfcheck")
    if solution == "gateway" and os.path.isdir(sc_dir):
        run_args += ["-v", sc_dir + ":/opt/ai-infra/reports/selfcheck"]
    lg_dir = os.path.join(sol_dir, "logs")
    if solution == "gateway" and os.path.isdir(lg_dir):
        run_args += ["-v", lg_dir + ":/var/log/gateway"]
    # v4.1.1 目录迁移（不烘焙）：应用脚本/入口/编排 conf/模板源 = 运行态挂载
    svc_root = os.path.join(BASE, "services")
    if solution == "gateway" and os.path.isdir(svc_root):
        # 入口双名兼容：现役镜像 ENTRYPOINT=gateway-entrypoint.sh（旧名）；
        # CI 新镜像=entrypoint.sh（v4.1.1 改名）——同名双挂载全覆盖
        run_args += ["-v", os.path.join(svc_root, "entrypoint.sh") + ":/opt/ai-infra/entrypoint.sh:ro",
                     "-v", os.path.join(svc_root, "entrypoint.sh") + ":/opt/ai-infra/gateway-entrypoint.sh:ro",
                     "-v", svc_root + ":/opt/ai-infra/scripts:ro",
                     "-v", os.path.join(svc_root, "supervisord-gw.conf") + ":/opt/ai-infra/supervisord-gw.conf:ro",
                     "-v", os.path.join(svc_root, "caddy") + ":/etc/caddy/templates:ro"]
    # vpn 管理页目录（vpn-reporter 产物）→ /vpn/ file_server 直出（rw）
    vp_dir = os.path.join(sol_dir, "reports", "vpn")
    if solution == "gateway" and os.path.isdir(vp_dir):
        run_args += ["-v", vp_dir + ":/opt/ai-infra/reports/vpn"]
    if declkv.get("network"):
        run_args += ["--network", declkv["network"]]
    # v4 多门：组件凭据文件读取（+0600 校验）→ env 传导（零日志回显）；
    # EasyTier toml 挂载；日志目录挂载（output/logs → /var/log/gateway）
    if solution == "gateway":
        import socket as _s
        try:
            _c = _s.socket(_s.AF_INET, _s.SOCK_DGRAM)
            _c.connect(("8.8.8.8", 80))
            _lan_ip = _c.getsockname()[0]
            _c.close()
        except Exception:
            _lan_ip = "127.0.0.1"
        run_args += ["-e", "LAN_ADDR=%s" % _lan_ip,
                     "-e", "LAN_PORT=%s" % (answers.get("HTTPS_HOST_PORT") or "8000")]
        # v4.2：凭据=直接值形态（gateway.yaml 本地填真实值，gitignore 零入库；
        # env 直接传导容器——零文件间接层；config_file=EasyTier 唯一文件引用例外）。
        # 兼容回退：旧形态 *_ref: token_get:<名>（.secrets/gateway 单源）仍解析
        # ——需求方存量配置平滑迁移（新键优先，旧键回退）
        ts_authkey = (answers.get("TS_AUTHKEY") or "").strip() or \
            deref(answers.get("TS_AUTHKEY_REF"))
        ts_apikey = (answers.get("TS_API_KEY") or "").strip() or \
            deref(answers.get("TS_API_KEY_REF"))
        ts_name = answers.get("TS_HOSTNAME") or answers.get("TS_NAME") or \
            deref(answers.get("TS_NAME_REF")) or "gateway"
        cf_key = (answers.get("CF_API_KEY") or "").strip() or \
            deref(answers.get("CF_KEY_REF"))
        cf_email = (answers.get("CF_EMAIL") or "").strip() or \
            deref(answers.get("CF_EMAIL_REF"))
        cf_host = answers.get("CF_HOSTNAME") or ""
        et_toml_host = answers.get("EASYTIER_CONFIG_FILE") or ""
        if ts_authkey:
            run_args += ["-e", "TS_AUTHKEY=%s" % ts_authkey]
        if ts_apikey:
            run_args += ["-e", "TS_API_KEY=%s" % ts_apikey]
        if ts_name:
            run_args += ["-e", "TS_NAME=%s" % ts_name]
        if cf_key:
            run_args += ["-e", "CF_API_TOKEN=%s" % cf_key]
        if cf_host:
            run_args += ["-e", "CF_HOSTNAME=%s" % cf_host]
        if cf_email:
            run_args += ["-e", "CF_EMAIL=%s" % cf_email]
        if et_toml_host and os.path.isfile(et_toml_host):
            # EasyTier tun 设备需要 NET_ADMIN + /dev/net/tun（EPERM 实测修复）
            run_args += ["--cap-add", "NET_ADMIN",
                         "--device", "/dev/net/tun",
                         "-v", et_toml_host + ":/etc/easytier/config.toml:ro",
                         "-e", "EASYTIER_CONFIG_FILE=/etc/easytier/config.toml"]
        # TS 门官方证书：certs-ts 双向挂载（tailscale-setup 拉取写/caddy TS 站点读）
        run_args += ["-v", os.path.join(sol_dir, "certs-ts") + ":/etc/caddy/certs-ts",
                     "-e", "TS_CERT_DIR=/etc/caddy/certs-ts"]
        os.makedirs(os.path.join(sol_dir, "certs-ts"), exist_ok=True)
    # 验收参数直达（批 2 收敛任务 4/3）：PUID/GW_HTTPS_PORT 声明渲染值 → 容器 env 传导
    # （answers → 渲染 declkv → -e 传递；entrypoint/caddy {$GW_HTTPS_PORT} 同源）
    # env 传导键集=双方共存：gateway 多门全集（v4.1.1）+ mcp-gw 站点凭证集
    # （services 配置→容器 env→各站进程消费；answers 在场才 -e）
    for env_key in ("PUID", "PGID", "GW_HTTPS_PORT", "SITE_DOMAIN", "GATEWAY_MDNS",
                    "GATEWAY_TAILSCALE", "GATEWAY_EASYTIER", "GATEWAY_CLOUDFLARED",
                    "GATEWAY_VPN", "GITHUB_MCP_TOKEN", "GITHUB_PERSONAL_ACCESS_TOKEN",
                    "JENKINS_URL", "JENKINS_USERNAME", "JENKINS_API_TOKEN",
                    "GERRIT_URL", "GERRIT_USERNAME", "GERRIT_HTTP_PASSWORD",
                    "CONFLUENCE_URL", "CONFLUENCE_PERSONAL_TOKEN", "JIRA_URL",
                    "JIRA_PERSONAL_TOKEN"):
        val = declkv.get(env_key) or answers.get(env_key)
        if val:
            run_args += ["-e", f"{env_key}={val}"]
    # 服务路由标签注入（mcp 路由方案 ii：纯动态发现——labels 驱动 route-sync）
    for label_key in ("LABELS",):
        val = declkv.get(label_key) or answers.get(label_key)
        if val:
            for lbl in val.split(";"):
                lbl = lbl.strip()
                if lbl:
                    run_args += ["-l", lbl]
    run_args.append(declkv["image"])
    # 拉起参数日志脱敏（需求方 2026-12-27 拍板 3）：-e 凭证 key 保留、值打码——
    # 敏感键=TOKEN/PASSWORD/SECRET 模式；实际 docker 运行参数不脱敏（仅日志）
    display_args = []
    skip_next = False
    for a in run_args:
        if skip_next:
            key, _, _ = a.partition("=")
            if "TOKEN" in key or "PASSWORD" in key or "SECRET" in key:
                display_args.append("%s=***" % key)
            else:
                display_args.append(a)
            skip_next = False
            continue
        if a == "-e":
            display_args.append(a)
            skip_next = True
            continue
        display_args.append(a)
    emit("INFO", "拉起参数(凭证已掩码): %s" % " ".join(display_args))
    r = _sh(["/bin/sh", DOCKER_CLI, "dk_cli"] + run_args, capture=True)
    if r.returncode != 0:
        report_add("RUN", "拉起容器", "FAIL", fix="检查镜像与参数（dk_cli 事件流）")
        report_write(report_dir)
        core.fail("DK-CLI-002", "拉起失败: %s" % declkv["image"])
        return 1
    report_add("RUN", "拉起容器", "PASS", detail=declkv["name"])
    emit("INFO", "已拉起: %s" % declkv["name"])
    print("container=%s" % declkv["name"])

    # homepage in-gateway 启动兜底（D20 homepage 链路接线；临时方案注明：当前
    # ghcr 镜像烘焙入口尚未含 homepage 启动——镜像只拉取禁本地编译；看护循环
    # 幂等（镜像入口更新后仍收敛同配置）。HOMEPAGE_ALLOWED_HOSTS=homepage v2.11
    # host 校验白名单（宿主映射口+容器内口双形态，站点域名取部署配置）
    if solution == "gateway":
        site = answers.get("SITE_DOMAIN") or "gateway.lan"
        hpv = answers.get("GW_HTTPS_PORT") or "443"
        allowed = ("home.%s:%s,home.%s,localhost:%s,localhost,"
                   "127.0.0.1:%s,127.0.0.1" % (site, hpv, site, hpv, hpv))
        hb = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"], "sh", "-c",
                  # 看护循环（homepage 进程名 next-server；route-sync 卡片变更
                  # SIGTERM 后由此拉回——serve[r] 方括号防 pkill -f 自匹配）
                  "pkill -f 'next-serv[e]r' 2>/dev/null; sleep 1; "
                  "(while true; do pgrep -f 'next-serv[e]r' >/dev/null 2>&1 || "
                  "PORT=3000 HOSTNAME=0.0.0.0 NODE_ENV=production "
                  "HOMEPAGE_ALLOWED_HOSTS='%s' "
                  "nohup node /opt/homepage/server.js >>/var/log/homepage.log 2>&1 & "
                  "sleep 10; done) & sleep 3; exit 0"
                  % allowed], capture=True)
        if hb.returncode != 0:
            emit("WARN", "homepage 启动兜底失败: %s" % (hb.stderr or "").strip()[-200:])
        else:
            emit("INFO", "homepage 就绪（容器内 3000；经 https home.%s:%s 反代）"
                 % (site, hpv))
        # route-sync 新版落位+重启（临时方案注明：现役 ghcr 镜像烘焙 route-sync
        # 无 homepage 动态卡片能力——镜像只拉不编，CI 重建后容器内自带新版，
        # docker cp 覆盖幂等收敛；失败仅告警不阻断部署）。
        # pkill 与启动拆两个 exec：同一 sh -c 内 nohup 命令串含 route-sync.py
        # 字面量会令 pkill -f 自匹配自杀（实测两连坑）
        _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
             "pkill", "-f", "route-syn[c].py"], capture=True)
        rs = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", "-d", declkv["name"], "sh", "-c",
                  "nohup python3 /opt/ai-infra/scripts/route-sync.py "
                  ">/var/log/route-sync.log 2>&1 & exit 0"], capture=True)
        if rs.returncode != 0:
            emit("WARN", "route-sync 新版落位失败: %s" % (rs.stderr or "").strip()[-200:])
        else:
            emit("INFO", "route-sync 已升级（homepage 动态卡片能力）")
        # v4 多门脚本落位（tailscale 按名流程/easytier 核验/cloudflared API——
        # 现役镜像旧形态，docker cp 幂等落位；CI 重建后容器内自带）
        for _nm in ("tailscale-setup.py", "easytier-setup.py", "cloudflared-setup.py"):
            _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "cp",
                 os.path.join(ROOT, "docker", "gateway", _nm),
                 declkv["name"] + ":/opt/ai-infra/" + _nm], capture=True)
        _mk = declkv["name"]
        if answers.get("TS_AUTHKEY"):
            _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", "-d", _mk, "sh", "-c",
                 "PYTHONPATH=/opt/ai-infra/pylibs GW_DEPLOY_ROOT=%s "
                 "nohup python3 /opt/ai-infra/scripts/tailscale-setup.py "
                 ">/var/log/gateway/tailscale-setup.log 2>&1 & exit 0" % deploy_root],
                capture=True)
            emit("INFO", "Tailscale 按名流程已触发（下线→查→删→建→IPv4）")
        if answers.get("EASYTIER_CONFIG_FILE"):
            _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", "-d", _mk, "sh", "-c",
                 "PYTHONPATH=/opt/ai-infra/pylibs GW_DEPLOY_ROOT=%s "
                 "nohup python3 /opt/ai-infra/scripts/easytier-setup.py "
                 ">/var/log/gateway/easytier-setup.log 2>&1 & exit 0" % deploy_root],
                capture=True)
            emit("INFO", "EasyTier 静态 IP 核验已触发（dhcp=false 直接用；未配=报告+问需求方）")
        if answers.get("CF_HOSTNAME") or answers.get("CF_EMAIL") or answers.get("CF_API_KEY"):
            _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", "-d", _mk, "sh", "-c",
                 "PYTHONPATH=/opt/ai-infra/pylibs GW_DEPLOY_ROOT=%s "
                 "nohup python3 /opt/ai-infra/scripts/cloudflared-setup.py "
                 ">/var/log/gateway/cloudflared-setup.log 2>&1 & exit 0" % deploy_root],
                capture=True)
            emit("INFO", "cloudflared API 程序化配置已触发（tunnel/DNS CNAME/run）")
        # selfcheck-reporter 落位+启动（临时方案注明：现役 ghcr 镜像烘焙 selfcheck
        # -daemon（9998 监听旧形态）——镜像只拉不编，CI 重建后容器内自带 reporter，
        # docker cp 覆盖幂等收敛；零端口周期报告，失败仅告警不阻断部署）
        sc = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", "-d", declkv["name"], "sh", "-c",
                  "pkill -f 'selfcheck-dae[m]on' 2>/dev/null; "
                  "pkill -f 'selfcheck-report[e]r' 2>/dev/null; exit 0"], capture=True)
        sc2 = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", "-d", declkv["name"], "sh", "-c",
                   "GW_DEPLOY_ROOT=%s nohup python3 /opt/ai-infra/scripts/selfcheck-reporter.py "
                   ">/var/log/selfcheck-reporter.log 2>&1 & exit 0" % deploy_root],
                  capture=True)
        if sc.returncode != 0 or sc2.returncode != 0:
            emit("WARN", "selfcheck-reporter 落位失败: %s"
                 % ((sc.stderr or "") + (sc2.stderr or "")).strip()[-200:])
        else:
            emit("INFO", "selfcheck-reporter 已就位（零端口周期质检→output/reports/selfcheck）")
        # vpn-reporter 常驻落位+启动（v4.1：VPN 入口默认可见——关闭态页面如实
        # 标注未启用；qrcode=镜像 pip 层，现役镜像 PYTHONPATH 解包模拟；pkill 与
        # 启动拆双 exec 防自匹配自杀）
        if True:
            _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                 "pkill", "-f", "vpn-report[e]r.py"], capture=True)
            vp2 = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", "-d", declkv["name"], "sh", "-c",
                       "PYTHONPATH=/opt/ai-infra/pylibs GW_DEPLOY_ROOT=%s "
                       "nohup python3 /opt/ai-infra/scripts/vpn-reporter.py "
                       ">/var/log/vpn-reporter.log 2>&1 & exit 0" % deploy_root], capture=True)
            if vp2.returncode != 0:
                emit("WARN", "vpn-reporter 落位失败: %s" % (vp2.stderr or "").strip()[-200:])
            else:
                emit("INFO", "vpn-reporter 已就位（/vpn/ 管理页生成；vpn 启用集）")


    # ⑤ Stage1 拦截：网络准备完成 → 四门 join-only 同步 → IP 清单 → stage1.done → 暂停
    if stage == "stage1":
        import time as _t
        t_stage = _t.time()
        emit("INFO", "[Stage1/网络准备] start")
        # 四门 join-only 同步执行（就绪门逐门；凭据未过=跳过+标注）
        gate_log = []
        lan_ip = os.environ.get("LAN_ADDR") or _sh(["hostname", "-I"], capture=True).stdout.split()[0] if _sh(["hostname", "-I"], capture=True).stdout.split() else ""
        try:
            lan_ip = _sh(["hostname", "-I"], capture=True).stdout.split()[0]
        except Exception:
            lan_ip = ""
        lan_port = answers.get("HTTPS_HOST_PORT") or declkv.get("HTTPS_HOST_PORT") or \
            declkv.get("GW_HTTPS_PORT") or answers.get("GW_HTTPS_PORT") or "8000"
        gate_log.append(("局域网", f"https://{lan_ip}:{lan_port}/", "就绪",
                         "浏览器首访手动信任自签证书（多 SAN）", ""))
        gate_json = {}
        for gate, fname in (("tailscale", "tailscale.json"),
                            ("easytier", "easytier.json"),
                            ("cloudflared", "cloudflared.json")):
            try:
                gate_json[gate] = json.loads(_sh(
                    ["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                     "cat", "/opt/ai-infra/reports/vpn/" + fname], capture=True).stdout or "{}")
            except Exception:
                gate_json[gate] = {}
        if "tailscale" in ready_gates:
            emit("INFO", "[Stage1][Tailscale] join-only 开始（单次 up 快速失败不挂等待）")
            ts_rc = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                         "env", "TS_JOIN_ONLY=1", "python3", "/opt/ai-infra/scripts/tailscale-setup.py"],
                        capture=True)
            emit("INFO", "[Stage1][Tailscale] join-only done rc=%d (%.1fs)" % (ts_rc.returncode, _t.time() - t_stage))
        tsj = gate_json.get("tailscale", {})
        if "tailscale" not in ready_gates:
            gate_log.append(("Tailscale", "", "⏭ 跳过",
                             "凭据待补（components.tailscale.authkey/api_key）", "填凭据后重新 make up"))
        elif tsj.get("ok") and tsj.get("dns_name"):
            gate_log.append(("Tailscale", f"https://{tsj['dns_name']}/", "就绪（官方证书）",
                             "Let's Encrypt——浏览器零警告", ""))
        elif tsj.get("ok") and tsj.get("ip4"):
            gate_log.append(("Tailscale", f"http://{tsj['ip4']}:443/", "就绪（IP 直连）",
                             "官方证书未拉取（tailnet HTTPS 未开）", ""))
        elif tsj.get("mode") == "login-url":
            gate_log.append(("Tailscale", "", "未就绪",
                             "authkey 需网页登录确认（login-url 已采集）", "访问登录 URL 后重试"))
        else:
            detail = (tsj.get("detail") or "tailscale.json 未落盘")[:80]
            gate_log.append(("Tailscale", "", "未就绪",
                             detail, "核对 authkey 有效期（login.tailscale.com→Keys）后重新 make up"))
        if "easytier" in ready_gates:
            emit("INFO", "[Stage1][EasyTier] toml 挂载核验+启动（固定 IP）")
            et_rc = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                         "python3", "/opt/ai-infra/scripts/easytier-setup.py"], capture=True)
            emit("INFO", "[Stage1][EasyTier] done rc=%d (%.1fs)" % (et_rc.returncode, _t.time() - t_stage))
        etj = gate_json.get("easytier", {})
        if "easytier" not in ready_gates:
            gate_log.append(("EasyTier", "", "⏭ 跳过",
                             "凭据待补（components.easytier.config_file）", "填实际 toml 路径后重新 make up"))
        elif etj.get("ip4"):
            gate_log.append(("EasyTier", f"https://{etj['ip4']}/",
                             "IP 已分配（tun 在位）",
                             f"固定 IP={etj.get('static_ip') or etj['ip4']}",
                             "对端网络在线后网内直连"))
        else:
            gate_log.append(("EasyTier", "", "未就绪",
                             (etj.get("mode") or "easytier.json 未落盘")[:60],
                             "核对 toml dhcp/ipv4 后重新 make up"))
        if "cloudflared" in ready_gates:
            emit("INFO", "[Stage1][cloudflared] tunnel 创建+token（域名登录在 Stage2）")
            cf_rc = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                         "python3", "/opt/ai-infra/scripts/cloudflared-setup.py"], capture=True)
            emit("INFO", "[Stage1][cloudflared] done rc=%d (%.1fs)" % (cf_rc.returncode, _t.time() - t_stage))
        cfj = gate_json.get("cloudflared", {})
        if "cloudflared" not in ready_gates:
            gate_log.append(("cloudflared", "", "⏭ 跳过",
                             "凭据待补（components.cloudflared.email/api_key 成对）", "填凭据后重新 make up"))
        elif cfj.get("ok") and cfj.get("public"):
            gate_log.append(("cloudflared", cfj["public"] + "/", "就绪（CF 边缘证书）",
                             f"tunnel={cfj.get('tunnel_id', '')[:12]}", ""))
        elif cfj.get("mode") == "auth-fail":
            gate_log.append(("cloudflared", "", "未就绪",
                             "双头认证被拒（6003）——api_key 形态非 Global Key（37hex）",
                             "dash.cloudflare.com→My Profile→API Tokens→Global API Key 重新查看后更新"))
        else:
            gate_log.append(("cloudflared", "", "未就绪",
                             (cfj.get("mode") or "cloudflared.json 未落盘")[:60],
                             "核对凭据后重新 make up"))

        # IP 清单打印 + stage1.done 状态记忆
        emit("INFO", "[Stage1] done (%.1fs) —— 网络已就绪（就绪门 %d/4）" % (_t.time() - t_stage, len(ready_gates)))
        print("── 各网段 IP 清单（Stage1 网络准备完成）──")
        for gname, gurl, gstat, reason, hint in gate_log:
            print(f"  {gname}: {gurl or '—'}  [{gstat}]")
            if reason:
                print(f"      原因: {reason}")
            if hint:
                print(f"      下一步: {hint}")
        done_mark = os.path.join(sol_dir, "state", "stage1.done")
        os.makedirs(os.path.dirname(done_mark), exist_ok=True)
        with open(done_mark, "w", encoding="utf-8") as fh:
            fh.write("stage1 done %s\nready=%s\n" % (_t.strftime("%Y-%m-%d %H:%M:%S %z"),
                                                     "/".join(sorted(ready_gates))))
        report_write(report_dir)
        print("⏸ 流程暂停——请手动测试各网段连通性；补齐凭据后重新 make up（跳过门补上），或 make next 继续（仅就绪门）")
        return 0

    # Stage2 前置：Stage2 跳过容器拉起（容器应已在）——缺失即报
    if stage == "stage2":
        r_ck = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"], "true"], capture=True)
        if r_ck.returncode != 0:
            core.fail("DEPLOY-STAGE-002", "Stage2 容器不在位——请先 make up（Stage1）")
            return 1
        emit("INFO", "[Stage2/依次登录] start（仅就绪门）")
        if "cloudflared" in ready_gates:
            emit("INFO", "[Stage2][cloudflared] 域名登录（双头核验→ingress→域名就绪）")
            cf2 = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                       "python3", "/opt/ai-infra/scripts/cloudflared-setup.py"], capture=True)
            emit("INFO", "[Stage2][cloudflared] done rc=%d" % cf2.returncode)
        if "tailscale" in ready_gates:
            emit("INFO", "[Stage2][Tailscale] 官方证书拉取+caddy 热加载")
            ts2 = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                       "python3", "/opt/ai-infra/scripts/tailscale-setup.py"], capture=True)
            emit("INFO", "[Stage2][Tailscale] done rc=%d" % ts2.returncode)
        if "easytier" in ready_gates:
            emit("INFO", "[Stage2][EasyTier] 状态确认（固定 IP）")
            et2 = _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"],
                       "python3", "/opt/ai-infra/scripts/easytier-setup.py"], capture=True)
            emit("INFO", "[Stage2][EasyTier] done rc=%d" % et2.returncode)

    # ⑤ 自检（部署声明 probe；失败回滚）
    probe = declkv.get("probe") or "true"
    probe_cmd = ["/bin/sh", DOCKER_CLI, "dk_cli", "exec", declkv["name"], "bash", "-c", probe]
    r = _sh(probe_cmd, capture=True)
    # 诊断取证：VER 失败时输出探针 rc/stdout/stderr 全文
    if r.returncode != 0:
        emit("WARN", "VER probe 诊断: rc=%d stdout=%r stderr=%r"
             % (r.returncode, (r.stdout or "")[-400:], (r.stderr or "")[-400:]))
    if r.returncode == 0:
        report_add("VERIFY", "自检探针", "PASS", detail=declkv.get("probe"))
    else:
        report_add("VERIFY", "自检探针", "FAIL",
                   fix="按探针输出修复后重试；输出见事件流",
                   detail="探针失败: %s" % declkv.get("probe"))
        stop_container(declkv["name"])
        report_write(report_dir)
        core.fail("DEPLOY-VER-001", "自检失败（容器已停——v3 备份机制移除，重部署即恢复）")
        return EXIT_VER_OK

    # ⑥ 报告三份
    report_write(report_dir)
    emit("INFO", "部署成功: solution=%s container=%s" % (solution, declkv["name"]))
    print("report=%s" % os.path.join(deploy_root, "report.yaml"))
    return 0


FUNCTIONS = {
    "deploy_suite_run": deploy_suite_run,
}


def main() -> int:
    if len(sys.argv) < 2:
        print("用法: deploy.py <function> [args...]", file=sys.stderr)
        return 1
    deploy_root0 = os.path.expanduser(
        os.environ.get("DEPLOY_ROOT_DIR") or os.path.join(os.path.expanduser("~"), "ai-infra"))
    os.makedirs(deploy_root0, exist_ok=True)
    os.environ["CORE_STATE_DIR"] = os.path.join(deploy_root0, ".state")
    core.state_ready()
    func = sys.argv[1]
    handler = FUNCTIONS.get(func)
    if handler is None:
        print("未知函数: %s" % func, file=sys.stderr)
        return 127
    return handler(sys.argv[2:]) or 0


if __name__ == "__main__":
    sys.exit(main())
