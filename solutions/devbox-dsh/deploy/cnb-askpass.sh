#!/bin/sh
# deploy/cnb-askpass.sh —— CNB 备份仓凭据 askpass（审查轮 C1 加固）
# 零明文形态：仅从 CNB_SECRETS 单源读取 CNB_BACK_GIT 并拆出密码段；
# 本脚本不含任何 token 内容（可入仓评审）；凭据不落盘、不进进程参数。
# 用法：CNB_SECRETS=<secrets 路径> git -c credential.helper= -c core.askPass=<本脚本> push …
# 远端 URL 形态（无密码、仅用户名）：https://cnb@cnb.cool/<org>/<repo>.git
SECRETS="${CNB_SECRETS:-/home/jenkins/.zeek/.secrets/cnb}"
case "$1" in
  *cnb.cool*)
    awk -F'"' '/^CNB_BACK_GIT/{print $2}' "$SECRETS" | sed -E 's|^https://cnb:([^@]+)@.*|\1|'
    ;;
  *)
    exit 1
    ;;
esac
