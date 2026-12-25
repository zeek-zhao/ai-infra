# BEGIN https（R-C：8000 即 HTTPS——certgen 自签；端口参数化 GW_HTTPS_PORT 对齐 ports.yaml）
# 服务路由=容器内标签动态发现（ai-infra.service.*）经 route-sync 拼装 import 段
https://:{{GW_HTTPS_PORT}} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	import /etc/caddy/dynamic/*.caddy
	handle {
		respond "ai-infra gateway"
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
		reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}}
	}
}
# END https
