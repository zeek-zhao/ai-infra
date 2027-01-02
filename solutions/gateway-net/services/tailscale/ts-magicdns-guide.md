# Tailscale 管理面开启说明（TS 域名官方证书前置条件）

## 概念
Tailscale 管理控制台（login.tailscale.com → DNS 标签页）有两个一次性开关：

1. **MagicDNS 开启**：启用 ts.net 域名解析——gateway 短名/长名域名生效
2. **HTTPS Certificates 开启**：tailscale 自动申请 Let's Encrypt 官方证书——tailscale cert 命令才能拉到证书

开启后 TS 域名形态官方证书零警告生效；不开=回退多 SAN 自签（浏览器警告但 TS IP 形态可用）。

## 操作步骤
1. 浏览器打开 login.tailscale.com
2. 左侧导航 → DNS
3. **MagicDNS** → Enable（一次性；后不可关除非明确降级）
4. **HTTPS Certificates** → Enable（一次性）
5. 容器内 tailscale cert gateway.<tailnet>.ts.net 即可拉取成功
6. 证书在位后由网关编排刷新 Caddyfile TS 站点条件渲染（gateway-app 域动作——证书经卷交接，本指引到官方证书落卷为止）

## 开/不开对照
| 状态 | TS 域名形态 | 证书 | 浏览器 |
|---|---|---|---|
| 开启 | https://gateway-1.tail0b7621.ts.net/ 官方证书 | Let's Encrypt 零警告 | ✓ |
| 未开启 | http://<TS IP>:443/ 多 SAN 自签 | 自签（手动信任） | ⚠ 警告 |
