# BEGIN https（R-C：8000 即 HTTPS——certgen 自签；端口参数化 GW_HTTPS_PORT 对齐 ports.yaml；
# caddy env 语法 {$GW_HTTPS_PORT:8000}——容器 env 由 deploy.py -e 传导）
https://:{$GW_HTTPS_PORT:8000} {
	tls {$TLS_CERT} {$TLS_KEY}
	handle /selfcheck/* {
		reverse_proxy 127.0.0.1:9998
	}
{{#if_eq GATEWAY_MCP "on"}}
	handle /mcp/* {
		reverse_proxy mcp-gw:8888
	}
{{/if_eq}}
	handle {
		respond "ai-infra gateway"
	}
}

https://home.{{SITE_DOMAIN}}:{$GW_HTTPS_PORT:8000} {
	tls {$TLS_CERT} {$TLS_KEY}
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
