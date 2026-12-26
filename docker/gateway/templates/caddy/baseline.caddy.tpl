{
	admin 127.0.0.1:2019
	auto_https off
}

# 纯局域网基线（全关默认）：健康自述 + 统一质检中心 HTTP 反代
:80 {
	respond "ai-infra gateway"
}

# 统一质检中心（R-A）：/selfcheck/* 反代自检守护进程（容器内 127.0.0.1:9998）
:80/selfcheck/* {
	reverse_proxy 127.0.0.1:9998
}
