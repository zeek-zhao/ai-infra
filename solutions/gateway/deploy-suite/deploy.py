#!/usr/bin/env python3
# solutions/gateway/deploy-suite/deploy.py —— gateway 部署编排（python 权威；原 common/deploy）
#
# 契约：contracts/deploy.yaml（deploy@1.0.0，待需求方确认）。
# 编排者原则：一切能力复用既有模块——preflight/render/backup/docker/core rpt
# 经各自 CLI 子进程调用，零重复实现（03 §4.1）。
#
# 六步编排（deploy_suite_run）：
#   ① 配置定位：--config || 部署根既有 <solution>.env || 备份（本地快照）恢复
#      || 内建默认（非交互）；显式 --config 不可读 → DEPLOY-CFG-001 exit 2
#   ② preflight（--skip-preflight 可跳）：阻断 → DEPLOY-PF-001 exit 1
#   ③ 渲染（rnd_render ×2 幂等逐字节比对——承缺陷 #4 语义）：失败 → CFG-001 exit 2
#   ④ pre-restore 快照（bak_create）→ 拉起（dk_cli run -d）
#   ⑤ 自检（部署声明 probe）：失败 → 停容器 + bak_restore 回滚 →
#      VER-001 exit 4（回滚成功）/ VER-002 exit 5（回滚失败）
#   ⑥ 报告（core rpt_* 三份）落部署根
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
# ROOT=仓根（#59 重组后本文件位于 solutions/gateway/deploy-suite/ 三层深——
# 原 2×dirname 解析到 solutions/ 致 import core ModuleNotFoundError；需求方 2026-12-26
# 批准本一行修复）
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(BASE)))

CORE_CLI = os.path.join(ROOT, "common", "core", "cli.sh")
RENDER_CLI = os.path.join(ROOT, "common", "render", "cli.sh")
DOCKER_CLI = os.path.join(ROOT, "common", "docker", "cli.sh")
BACKUP_CLI = os.path.join(ROOT, "common", "backup", "cli.sh")
PREFLIGHT = os.path.join(ROOT, "scripts", "preflight.sh")
CLI_GW = os.path.join(ROOT, "solutions", "gateway", "core-gw", "cli.sh")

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


def report_write(deploy_root, solution):
    """经 core rpt_* 三份落部署根（尽力而为，失败不改变编排退出码）。"""
    try:
        host = os.uname().nodename
        core_cli = ["/bin/sh", CORE_CLI]
        _sh(core_cli + ["rpt_init", "deploy", "--solution", solution, "--host", host])
        for iid, name, status, fix, detail in REPORT_ITEMS:
            args = ["rpt_item", iid, name, status]
            if status == "FAIL":
                args += ["--fix", fix or "见事件流"]
            if detail:
                args += ["--detail", detail]
            _sh(core_cli + args)
        _sh(core_cli + ["rpt_finish"])
        _sh(core_cli + ["rpt_write", deploy_root])
    except Exception as exc:  # noqa: BLE001
        emit("WARN", "报告写出失败: %s" % exc)


def stop_container(name):
    """停并移除方案容器（尽力而为）。"""
    try:
        _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "rm", "-f", name], capture=True)
    except Exception:
        pass


def on_sigint(signum, frame):
    emit("WARN", "SIGINT 用户中止：尽力回滚")
    if CONTAINER:
        stop_container(CONTAINER)
    report_write(os.path.expanduser("~/ai-infra"), "devbox-ssh")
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
    os.environ["CORE_STATE_DIR"] = os.path.join(deploy_root, solution, "state")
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
    # 备份（本地快照）恢复路径
    r = _sh(["/bin/sh", BACKUP_CLI, "bak_latest", solution,
             "--backup-root", os.path.join(deploy_root, "backups")], capture=True)
    latest = ""
    for line in (r.stdout or "").splitlines():
        if line.startswith("latest="):
            latest = line[len("latest="):]
    if latest:
        tmp = os.path.join(deploy_root, ".restore")
        _sh(["/bin/sh", BACKUP_CLI, "bak_restore", latest, tmp], capture=True)
        envf = os.path.join(tmp, solution + ".env")
        if os.path.isfile(envf):
            answers.update(read_answers(envf))
            return answers, 0, skip_pf, deploy_root, solution, "backup"
    # 全部默认（非交互）
    return answers, 0, skip_pf, deploy_root, solution, "defaults"


def declared_host_port(solution, answers):
    """PF-001 语义修正（批 2 收敛）：preflight 端口占用检查=声明 host_port
    （config/ports.yaml 真源；宿主侧检查）——非容器内 port。无声明回退容器 port。"""
    ports_yaml = os.path.join(ROOT, "config", "ports.yaml")
    try:
        import yaml
        doc = yaml.safe_load(open(ports_yaml, encoding="utf-8"))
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
    r = _sh(["/bin/sh", PREFLIGHT, "--deploy-root", deploy_root, "--port", str(hp)])
    return r.returncode == 0


def do_render(solution, deploy_root, answers):
    """渲染声明两遍并逐字节比对。返回 (decl 路径, None) 或 (None, 失败消息)。"""
    tpl = os.path.join(ROOT, "solutions", solution, "deploy", "declaration.tpl")
    if not os.path.isfile(tpl):
        return None, "声明模板缺失: %s" % tpl
    # 收敛 v2：声明渲染工作目录=方案子目录 state/（按方案隔离）
    work = os.path.join(deploy_root, solution, "state", "render")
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
    doc = yaml.safe_load(open(ports_yaml, encoding="utf-8"))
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


def deploy_suite_run(argv):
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

    # ── 收敛 v2：按方案隔离部署目录 + config.yaml 唯一源（gateway 最小可用）──
    sol_dir = os.path.join(deploy_root, solution)
    os.makedirs(sol_dir, exist_ok=True)
    for sub in ("certs", "render", "state"):
        os.makedirs(os.path.join(sol_dir, sub), exist_ok=True)
    config_yaml = os.path.join(sol_dir, "config.yaml")
    if solution == "gateway":
        # CORE_STATE_DIR=方案子目录（gateway 部署全部读写限定 gateway/ 内）
        os.environ["CORE_STATE_DIR"] = os.path.join(sol_dir, "state")
        core.state_ready()
        # PUID/PGID 缺省=宿主探测（id -u/id -g 动态）
        answers.setdefault("PUID", str(os.getuid()))
        answers.setdefault("PGID", str(os.getgid()))
        # 最小交互提示（仅 TTY 且无显式 answers 文件——问三样：部署根/HTTPS 端口/组网开关）
        if cfg_src == "defaults" and sys.stdin.isatty():
            try:
                val = input(f"[deploy] 部署根 [{deploy_root}]: ").strip()
                if val:
                    deploy_root = os.path.expanduser(val)
                    sol_dir = os.path.join(deploy_root, solution)
                    for sub in ("certs", "render", "state"):
                        os.makedirs(os.path.join(sol_dir, sub), exist_ok=True)
                    os.environ["CORE_STATE_DIR"] = os.path.join(sol_dir, "state")
                val = input("[deploy] HTTPS 端口 [8000]: ").strip()
                if val:
                    answers["GW_HTTPS_PORT"] = val
                for comp in ("TAILSCALE", "EASYTIER", "CLOUDFLARED"):
                    yn = input(f"[deploy] 组网组件 {comp} 启用? [y/N]: ").strip().lower()
                    if yn == "y":
                        answers[f"GATEWAY_{comp}"] = "true"
            except EOFError:
                pass
        # config.yaml 唯一源：不存在=answers 种子落盘；存在=读回权威覆盖 answers
        if os.path.isfile(config_yaml):
            with open(config_yaml, encoding="utf-8") as fh:
                for line in fh:
                    line = line.strip()
                    if not line or line.startswith("#") or ":" not in line:
                        continue
                    k, v = line.split(":", 1)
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

    # 拆旧（批 2 收敛任务 2）：本项目容器按名过滤拆除——旧实例占用声明 host_port
    # 时 preflight 不再自阻断（幂等重部署：真占用=非本项目进程才阻断）
    stop_container(container)

    # ② preflight
    if not skip_pf:
        ok = do_preflight(deploy_root, answers)
        if ok:
            report_add("PF", "部署前预检", "PASS", detail="preflight 全部 PASS")
        else:
            report_add("PF", "部署前预检", "FAIL",
                       fix="按 preflight 报告 FAIL 项处理，或 --skip-preflight 强制继续",
                       detail="preflight 存在阻断项")
            report_write(deploy_root, solution)
            core.fail("DEPLOY-PF-001", "预检存在阻断项（--skip-preflight 可跳过）")
            return EXIT_PF
    else:
        report_add("PF", "部署前预检", "SKIP", detail="--skip-preflight 跳过")

    # ③ 渲染（幂等复验）
    answers_env = os.path.join(deploy_root, solution, "state", "answers.env")
    os.makedirs(os.path.dirname(answers_env), exist_ok=True)
    with open(answers_env, "w", encoding="utf-8") as fh:
        for k in sorted(answers):
            fh.write("%s=%s\n" % (k, answers[k]))
    # 权限 hygiene（需求方 2026-12-27 拍板：answers 0600——站点凭证零入库红线的
    # 落盘侧配套；answers 可能含 services.* 凭证）
    os.chmod(answers_env, 0o600)
    answers["ANSWERS_FILE"] = answers_env
    decl, err = do_render(solution, deploy_root, answers)
    if decl is None:
        report_add("RND", "声明渲染", "FAIL", fix="检查部署声明模板与答案", detail=err)
        report_write(deploy_root, solution)
        core.fail("DEPLOY-CFG-001", "声明渲染失败: %s" % err)
        return EXIT_CFG
    report_add("RND", "声明渲染", "PASS", detail="幂等复验通过")
    declkv = parse_declaration(decl)
    print("declaration=%s" % decl)

    # pre-restore 快照（restore.yaml 布局）
    sol_dir = os.path.join(deploy_root, solution)
    os.makedirs(sol_dir, exist_ok=True)
    r = _sh(["/bin/sh", BACKUP_CLI, "bak_create", deploy_root, solution,
             "--backup-root", os.path.join(deploy_root, "backups")], capture=True)
    snap = ""
    for line in (r.stdout or "").splitlines():
        if line.startswith("snapshot="):
            snap = line[len("snapshot="):]
    if r.returncode != 0 or not snap:
        report_add("SNAP", "pre-restore 快照", "FAIL", fix="检查部署根可写", detail="bak_create 失败")
        report_write(deploy_root, solution)
        core.fail("CORE-FS-001", "pre-restore 快照创建失败")
        return 1
    report_add("SNAP", "pre-restore 快照", "PASS", detail=snap)
    print("snapshot=%s" % snap)



    # ④ 拉起（替换式：先删同名旧容器，重复部署幂等）
    stop_container(declkv["name"])
    run_args = ["run", "-d", "--name", declkv["name"]]
    # 端口映射真源=config/ports.yaml（host_port 字段，D29）：有映射即用（异端口
    # 8888→22 形态）；真源无映射且声明 published=true → 退化同端口；都不满足不发布
    maps = port_mappings(solution, declkv["port"])
    for mp in maps:
        run_args += ["-p", mp]
    if not maps and declkv.get("published") == "true":
        # 端口暴露规则（需求方 2026-12-27 拍板）：1:1 直映射，禁回环前缀
        run_args += ["-p", "%s:%s" % (declkv["port"], declkv["port"])]
    # 收敛 v2：GW_HTTPS_PORT 手编联动（gateway）——映射宿主端口与 caddy 监听同源
    # （重建 -p 对：移除旧 "-p","宿主:容器" 二元组，替换为 GW_HTTPS_PORT 成对映射）
    # 端口暴露规则（需求方 2026-12-27 拍板）：1:1 直映射，禁回环前缀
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
        run_args = cleaned + ["-p", "%s:%s" % (hp, hp),
                              "-p", "9999:9999"]
    # G+D 同网互通前置：声明 network 在位 → docker network create（幂等）
    net_name = declkv.get("network")
    if net_name:
        _sh(["/bin/sh", DOCKER_CLI, "dk_cli", "network", "create", net_name], capture=True)

    # R-C 前置：gateway 部署时宿主 certgen（收敛 v2：产物落 <部署根>/gateway/certs/
    # ——部署侧可写；容器 ro 挂载使用，消容器内 openssl 生成的 ro 报错）
    certs_dir = os.path.join(sol_dir, "certs")
    if solution == "gateway":
        cg = _sh(["bash", os.path.join(ROOT, "docker", "gateway", "certgen.sh"),
                  certs_dir, "gateway.ai-infra.lan"], capture=True)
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
            "GW_TPL_DIR=" + os.path.join(ROOT, "docker", "gateway", "templates"),
            "/bin/sh", CLI_GW, "gw_render_entries", "--config", decl,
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
            core_fail("CORE-FS-001",
                      "渲染产物校验未过（" + "；".join(missing) + "）")
    if solution == "gateway" and os.path.isfile(caddy_rendered):
        run_args += ["-v", caddy_rendered + ":/etc/caddy/Caddyfile:ro"]
    if declkv.get("network"):
        run_args += ["--network", declkv["network"]]
    # 验收参数直达（批 2 收敛任务 4/3）：PUID/GW_HTTPS_PORT 声明渲染值 → 容器 env 传导
    # （answers → 渲染 declkv → -e 传递；entrypoint/caddy {$GW_HTTPS_PORT} 同源）
    # mcp-gw 站点凭证传导（需求方 2026-12-27 拍板：services 配置→容器 env→各站进程
    # 消费——github 双键/jenkins/gerrit/atlassian 全键；answers 在场才 -e）
    for env_key in ("PUID", "PGID", "GW_HTTPS_PORT", "GATEWAY_TAILSCALE",
                    "GATEWAY_EASYTIER", "GATEWAY_CLOUDFLARED", "GITHUB_MCP_TOKEN",
                    "GITHUB_PERSONAL_ACCESS_TOKEN", "JENKINS_URL", "JENKINS_USERNAME",
                    "JENKINS_API_TOKEN", "GERRIT_URL", "GERRIT_USERNAME",
                    "GERRIT_HTTP_PASSWORD", "CONFLUENCE_URL", "CONFLUENCE_PERSONAL_TOKEN",
                    "JIRA_URL", "JIRA_PERSONAL_TOKEN"):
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
        report_write(deploy_root, solution)
        core.fail("DK-CLI-002", "拉起失败: %s" % declkv["image"])
        return 1
    report_add("RUN", "拉起容器", "PASS", detail=declkv["name"])
    emit("INFO", "已拉起: %s" % declkv["name"])
    print("container=%s" % declkv["name"])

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
                   fix="按探针输出修复后重试；回滚快照见报告 artifacts",
                   detail="探针失败: %s" % declkv.get("probe"))
        stop_container(declkv["name"])
        rb = _sh(["/bin/sh", BACKUP_CLI, "bak_restore", snap, sol_dir], capture=True)
        if rb.returncode == 0:
            report_add("ROLLBACK", "回滚", "PASS", detail="容器已停 + 快照已恢复")
            report_write(deploy_root, solution)
            core.fail("DEPLOY-VER-001", "自检失败，已成功回滚")
            return EXIT_VER_OK
        report_add("ROLLBACK", "回滚", "FAIL", fix="立即人工介入，使用 L4 从备份仓重建")
        report_write(deploy_root, solution)
        core.fail("DEPLOY-VER-002", "自检失败且回滚失败")
        return EXIT_VER_FAIL

    # ⑥ 报告三份
    report_write(deploy_root, solution)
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
