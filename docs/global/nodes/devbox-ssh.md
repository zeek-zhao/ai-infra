# Dockerfile.devbox-ssh ★精简版（交付镜像）

| 项 | 值 |
|---|---|
| FROM | devbox-base + node + python + go + cli(含vim+LazyVim) + monitor |
| 全名 | ghcr.io/zeek-zhao/ai-infra/devbox-ssh:<tag> |
| 职责 | 日常开发交付物：SSH + Web 终端 + 文件浏览 + 监控 + 三语言工具链 + cli 全套 |
| tag | stable / stable-<yyyymmdd>（retain 3） |
| 状态 | 待需求方核对软件清单 |

## 端口【标准端口｜宿主映射】
| 端口 | 服务 | 宿主映射 |
|---|---|---|
| 22 | SSH（openssh-server） | **宿主 8888 映射 ✅（常驻，需求方指定）**；另可经 Tailscale SSH / EasyTier 网内直达（0 映射） |
| 7681 | ttyd（Web 终端） | ❌ 经 gateway 反代 |
| 8081/8082 | FileBrowser | ❌ 经 gateway 反代 |
| 3000 | 预留（dev 服务） | ❌ |

## 组成
- openssh-server（core 内已装，本层起 sshd）
- ttyd、FileBrowser（apt/官方二进制，版本 ARG）
- monitor 全套、cli 全套（omz+插件+vim+LazyVim）、node/python/go
- 双卷 /home/dev + /work；PUID/PGID 归一；volume-init 模板拷贝
