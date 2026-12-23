# BEGIN https（R-C：8000 即 HTTPS——certgen 自签；产物路径由部署根注入渲染）
https://:8443 {
	tls {{TLS_CERT}} {{TLS_KEY}}
	respond "ai-infra gateway"
}

https://:8443/selfcheck/* {
	tls {{TLS_CERT}} {{TLS_KEY}}
	reverse_proxy 127.0.0.1:9998
}

https://home.{{SITE_DOMAIN}}:8443 {
	tls {{TLS_CERT}} {{TLS_KEY}}
	reverse_proxy 127.0.0.1:{{PORT_HOMEPAGE}}
}

https://home.{{SITE_DOMAIN}}:8443/selfcheck/* {
	tls {{TLS_CERT}} {{TLS_KEY}}
	reverse_proxy 127.0.0.1:9998
}
# END https
