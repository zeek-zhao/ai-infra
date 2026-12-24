# BEGIN homepage
# 导航首页（config/ports.yaml 真源：gateway/homepage 3000）
http://home.{{SITE_DOMAIN}}:80 {
	reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}}
}
# END homepage

# 统一质检卡片同站路由（homepage 卡片点击 → /selfcheck 报告页）
http://home.{{SITE_DOMAIN}}:80/selfcheck/* {
	reverse_proxy 127.0.0.1:9998
}

# G+D 组合：devbox 服务路由（G+D 同网容器名解析——deploy 编排 network 前置）
http://home.{{SITE_DOMAIN}}:80/ttyd/* {
	reverse_proxy devbox-ssh:7681
}

http://home.{{SITE_DOMAIN}}:80/files/* {
	reverse_proxy devbox-ssh:8081
}

http://home.{{SITE_DOMAIN}}:80/files-sys/* {
	reverse_proxy devbox-ssh:8082
}
