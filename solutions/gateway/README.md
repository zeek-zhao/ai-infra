# gateway

> 统一入口网关（TLS 反代+空 homepage+四门组网接入）——八命令流（compose 薄层形态）。

## 快速开始

```
make config  # 生成 gateway.yaml（sample 副本——按注释填写凭据/端口）
make env     # 渲染 compose/.env（gateway.yaml → compose 变量，同源零漂移）
make up      # 一命令全自动：Stage1 网络→探针→Stage2 服务→终态清单
make check   # 部署后自检（容器/三门/证书/发现器名录——报告落 runtime/logs）
```

## 八命令流

| 命令 | 做什么 | 预期输出 | 排障 |
|---|---|---|---|
| `make config` | 生成 gateway.yaml（sample 副本；已存在即不动） | 「已生成/已存在: gateway.yaml」 | 文件在别处=`CONFIG_YAML=路径` 显式传入 |
| `make env` | gateway.yaml → compose/.env（同源渲染；凭据零入库） | 「compose/.env 渲染完成（9 键）」 | gateway.yaml 缺失=❌ 先 make config |
| `make up` | 一命令全自动：Stage1 网络（四门 join/tun/tunnel+连通探针）→ Stage2 网关本体（caddy 三门+发现器）→ 终态清单 | 状态表逐项（✓成功/⏭跳过+原因）+汇总 N/4 | 某门 ⏭=原因+下一步指引在表内；补齐凭据重新 make up |
| `make check` | 部署后自检：容器×2/三门 curl/证书有效期/发现器名录 | 自检报告（PASS/FAIL 计数）| 报告落 runtime/logs/check-report.txt |
| `make reload` | 凭据/配置改后热生效（=重新 make up 全链重建） | 同 make up | — |
| `make logs` | 双容器日志跟随 | compose logs | — |
| `make down` | 双容器停止+stage1 状态清 | 「双容器与 stage1 状态已清」 | runtime/ 保留（数据不丢） |
| `make help` | 命令清单 | — | — |

## 目录结构

```
solutions/gateway/
├── Makefile            ← 八命令 compose 薄层
├── compose/            ← docker-compose.yml（.env=make env 渲染产物 gitignore）
├── services/           ← 运行态挂载群（entrypoint/四门 setup/net-discover/check 等）
├── gateway.sample.yaml ← 配置唯一事实源（v4.2 直接值形态）
├── runtime/            ← 全部挂载产物（gitignore：certs/certs-ts/state/shared-conf/homepage/logs）
├── tests/gateway.bats  ← 断言
└── README.md           ← 本文档
```

## 凭据纪律

- 凭据=直接值空串占位（sample）——**真实值仅落本地 gateway.yaml（gitignore 零入库）**
- 编排直接经 env 传导容器（零文件间接层）
- Tailscale authkey：login.tailscale.com→Settings→Keys（reusable 推荐）
- Tailscale API key：api.tailscale.com→Settings→Keys
- Cloudflare：dash.cloudflare.com→My Profile→API Tokens→**Global API Key**（37hex 双头认证）+ 登录邮箱
- EasyTier：唯一文件引用例外（toml 含网络密钥——config_file 填实际路径）

## 门地址（部署后）

| 门 | 地址 | 证书 |
|---|---|---|
| LAN | https://\<宿主IP\>:8000/ | 多 SAN 自签（首访手动信任） |
| Tailscale | https://gateway-\<N\>.\<tailnet\>.ts.net/ | Let's Encrypt 官方（零警告） |
| EasyTier | https://10.126.126.10/（固定） | 多 SAN 自签 |
| cloudflared | https://vpn.\<zone\>/ | CF 边缘（隧道终止） |

## Stage2 compose 双服务

- **gateway-net**：TS tailscaled（host 栈 kernel tun）+ET easytier-core——网络状态保持常驻
- **gateway-app**：net-discover（ai-infra-net 发现→caddy 热加载）+caddy 单进程（多 SAN+TS SNI 三门站点）
- 安全收敛：NET_ADMIN（tun 必需）+/dev/net/tun+docker.sock 只读——无特权容器

version: 4.3.0
