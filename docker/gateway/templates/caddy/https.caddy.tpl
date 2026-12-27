# BEGIN https（R-C：8000 即 HTTPS——certgen 自签；端口参数化 GW_HTTPS_PORT 对齐 ports.yaml）
# 服务路由=容器内标签动态发现（ai-infra.service.*）经 route-sync 拼装 import 段
# 默认站点=homepage 服务门户（LAN 直连任意 Host 即达 homepage UI；header_up 把
# Host 归一为 home.<域名>——消 gethomepage v2.11 host 校验对 LAN IP 访问的 400）
https://:{{GW_HTTPS_PORT}} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	import /etc/caddy/dynamic/*.caddy
	handle /ttyd/* {
		reverse_proxy devbox-ssh:7681
	}
	handle /files/* {
		reverse_proxy devbox-ssh:8081
	}
	handle /files-sys/* {
		reverse_proxy devbox-ssh:8082
	}
	handle {
		reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}} {
			header_up Host home.{{SITE_DOMAIN}}
		}
	}
}

https://home.{{SITE_DOMAIN}}:{{GW_HTTPS_PORT}} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	handle /ttyd/* {
		reverse_proxy devbox-ssh:7681
	}
	handle /files/* {
		reverse_proxy devbox-ssh:8081
	}
	handle /files-sys/* {
		reverse_proxy devbox-ssh:8082
	}
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	handle {
		reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}} {
			header_up Host home.{{SITE_DOMAIN}}
		}
	}
}
# END https
