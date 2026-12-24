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

# 遗留注记（批 2 收敛轮）：/selfcheck 经 caddy 反代响应体空（daemon 直探 1649 正常）——未定位，留批 3；
# homepage 卡片点击当前=触发自检（daemon 执行）但报告体需直探 9998 或待批 3 修反代链路
