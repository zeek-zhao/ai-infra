#!/bin/sh
# docker/magpie-gw/entrypoint.sh —— magpie-gw 容器入口（D18 /data 卷首启播种 → exec）
#
# 数据持久化选型（升级=换镜像不换卷）：卷内数据首启由 volume-init 计划式播种
# （vi_apply 种子 /opt/magpie-gw/seed → /data），播种标记落卷内（.ai-infra-vi-applied）；
# 卷已初始化则跳过——升级换镜像后重跑本入口幂等，卷内用户数据不受镜像换代影响。
# 运行用户：镜像 USER magpie(10002)（/data 构建期烘焙属主，首启空卷继承镜像目录属主）。
set -eu
SEED=/opt/magpie-gw/seed
DATA=/data

if [ -x /usr/lib/ai-infra/volume-init/cli.sh ] && [ ! -f "$DATA/.ai-infra-vi-applied" ]; then
  # 经 cli.sh 分发（init.sh 仅定义函数；cli.sh 为命令行分发器，dash 兼容）
  /usr/lib/ai-infra/volume-init/cli.sh vi_apply "$SEED" "$DATA"
  : > "$DATA/.ai-infra-vi-applied"
fi

exec "$@"
