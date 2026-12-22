# Dockerfile.devbox-base（缓存中间层 · 原名 runtime，v9 改名）

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | 用户机制层：模板种子 + volume-init + entrypoint + 双卷约定（**不背语言**，语言由交付层叠加） |
| 状态 | 待需求方核对 |

## 内容
- /opt/ai-infra/skel/：.zshrc、omz 定制、.vimrc+LazyVim 模板、gitconfig、工具配置（来自 cli 层模板）
- /opt/ai-infra/seed/：首启种子
- /usr/lib/ai-infra/volume-init/：ai-infra 计划式拷贝（copy/preserve/skip）
- /opt/ai-infra/entrypoint.sh：PUID/PGID 归一 → vi_plan/vi_apply → gosu 降权

## ENV / 卷
- PUID=1000 PGID=1000 DEV_USER=dev DEV_HOME=/home/dev
- VOLUME /home/dev（用户数据+模板+升级产物）、/work（工作区）

## preserve 默认清单（W4）
- .zsh_history、.gitconfig、.ssh/、.nvm/、.oh-my-zsh/custom/、.vim/、LazyVim 数据
