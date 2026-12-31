# gateway 四项方案（PLAN v2——零代码改动方案轮；需求方确认后实施）

> **v3 更新**（需求方拍板）：ET 就绪条件新增=局域网其他 IP 发现+ping≥1 通；ET config 挂载=yaml 变量驱动（gateway.yaml config_file → compose volumes ${ET_CONFIG}）

## 1) tailnet 两开关 API 代开尝试（先试后报）

### 探测结论（net 容器实测——TS_API_KEY Bearer）
Tailscale v2 API 无 MagicDNS/HTTPS Certificates 开启端点——这两个开关
仅管理控制台网页可操作（API 未暴露）→ 不可代开，需求方手动指引文档已落位
services/ts-magicdns-guide.md

## 2) ET 测试 IP=10.126.126.10 保持+连通检测脚本（新增就绪判据：局域网其他 IP 发现+ping≥1 通）

### 就绪条件更新（需求方拍板）
- tun IP=10.126.126.10 保持（toml 不改）
- **新增正常条件=发现局域网其他 IP 且至少 ping 通一个**（easytier-check.sh 增加：
  路由/对端表→局域网 IP 发现→ping 探测≥1 通=就绪判据——不通=未就绪+原因）

### 连通检测脚本方案（make et-check 独立目标）
services/easytier-check.sh:
1. tun0 在位（/proc/net/dev）
2. tun0 IP=SIOCGIFADDR ioctl 读（确绑校验）
3. 本地 curl https://10.126.126.10:443/ 探针
4. 对端可达（easytier 日志 connecting→connected）
输出 PASS/FAIL 逐项+汇总

### .64 对齐
toml 改写（需求方确认 .64 后 sed 替换既有 .10）
certgen SAN 从 toml 解析派生（easytier-ip.py 自动跟随）

## 3) 单配置文件挂载（禁双挂载）
compose 单 mount 改为 file-bind：runtime/shared-conf/easytier/config.toml:/etc/easytier/config.toml:ro
（目录挂载→file bind 消遮蔽/竞态——单文件单挂载）

## 4) 删除清单
| 项 | 建议 |
|---|---|
| PLAN.md | 保留（历史参考） |
| ts-magicdns-guide.md | 保留（需求方操作指引） |
| check.sh | 保留（make check 消费） |
| env-render.py | 保留（make env 消费） |
| easytier-ip.py | 保留（certs 消费） |
| stage1-report.py | 保留（up 消费） |
| supervisord-gw.conf | 删除（净容器形态未消费） |
| Makefile 内嵌 DEPLOY_CFG/RENDER_VARS/DECL 段 | 清理（deploy.py 退役后渲染链=死代码） |
| gateway.yaml 头注释残留 | 精简 |

## 验证
make certs/env/up/check 全链+三门 curl+make reload+bats+sh -n lint
