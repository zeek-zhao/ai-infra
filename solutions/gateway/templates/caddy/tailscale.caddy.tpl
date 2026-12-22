# BEGIN tailscale
# tailnet 侧入口（authkey 经 token_get:TS_AUTHKEY 注入，零明文）
http://ts.{{SITE_DOMAIN}}:80 {
	respond "tailscale entry"
}
# END tailscale
