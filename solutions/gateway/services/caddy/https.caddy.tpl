# BEGIN https（R-C：全程 HTTPS——certgen 自签；端口参数化 GW_HTTPS_PORT）
# v3 双端口两类：GW_HTTPS_PORT=容器内统一 HTTPS 入口（默认 443）；
# 宿主映射 LAN 入口=部署编排 -p <https_host_port>:443（sample 独立键组）
#
# 按服务分模板（静态/动态双轨）：
#   静态轨=services/*.caddy（selfcheck/homepage/devbox——部署侧渲染，只读挂载，
#          站点内 import 展开；字母序=无路径兜底块最后生效由 caddy handle
#          最长匹配保证，顺序无关）
#   动态轨=dynamic/*.caddy（route-sync 标签发现——勿手编）
https://:{{GW_HTTPS_PORT}} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	import /etc/caddy/services/*.caddy
	import /etc/caddy/dynamic/*.caddy
}

https://home.{{SITE_DOMAIN}}:{{GW_HTTPS_PORT}} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	import /etc/caddy/services/*.caddy
	import /etc/caddy/dynamic/*.caddy
}
# END https
