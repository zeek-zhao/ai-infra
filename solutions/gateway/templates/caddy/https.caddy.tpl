# BEGIN https（R-C：8000 即 HTTPS——certgen 自签；产物路径由部署根注入渲染）
https://:{$GW_HTTPS_PORT:8000} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	respond "ai-infra gateway"
}

https://:8443/selfcheck/* {
	tls {{TLS_CERT}} {{TLS_KEY}}
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	handle {
		respond "ai-infra gateway"
	}
}

https://home.{{SITE_DOMAIN}}:{$GW_HTTPS_PORT:8000} {
	tls {{TLS_CERT}} {{TLS_KEY}}
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
	handle {
		reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}}
	}
}
# END https
