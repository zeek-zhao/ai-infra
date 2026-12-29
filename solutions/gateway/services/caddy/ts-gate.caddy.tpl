# BEGIN gate: tailscale（TS 门官方证书站点——MagicDNS 域名）
# 仅 tailnet 注册且官方证书在位时渲染（gateway.sh 条件拼装）；
# 证书=Let's Encrypt 官方（tailscale cert 拉取）——浏览器零警告
https://{TS_DNS_NAME} {
	tls {TS_CERT_FILE} {TS_KEY_FILE}
	import services/*.caddy
}
# END gate: tailscale
