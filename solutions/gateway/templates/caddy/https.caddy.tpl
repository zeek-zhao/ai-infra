# BEGIN https（R-C：8000 即 HTTPS——certgen 自签；端口参数化 GW_HTTPS_PORT 对齐 ports.yaml）
https://{{GW_HTTPS_PORT}} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	handle /selfcheck/* {
		# 遗留注记：reverse_proxy 链路响应体空（daemon 直探 1649 正常）——未定位，留批 3
		reverse_proxy 127.0.0.1:9998
	}
	handle {
		respond "ai-infra gateway" 200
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
