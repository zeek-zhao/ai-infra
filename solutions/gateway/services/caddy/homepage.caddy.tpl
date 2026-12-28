# BEGIN service: homepage（导航首页兜底——任意 Host 进 UI）
# 兜底 handle=最长路径匹配规则下的缺省服务（/selfcheck /ttyd /files 等具体路径
# 先行互斥匹配）；header_up 把任意访问 Host 归一 home.<域名>——消 gethomepage
# v2.11 host 校验对 LAN IP 访问的 400（LAN 视角门户根因修复）
handle {
	reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}} {
		header_up Host home.{{SITE_DOMAIN}}
	}
}
# END service: homepage
