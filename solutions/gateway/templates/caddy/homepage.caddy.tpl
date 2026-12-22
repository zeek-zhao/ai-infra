# BEGIN homepage
# 导航首页（config/ports.yaml 真源：gateway/homepage 3000）
http://home.{{SITE_DOMAIN}}:80 {
	reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}}
}
# END homepage
