# BEGIN cloudflared
# cloudflared 隧道回源（token 经 token_get:CF_KEY 注入，零明文）
http://cf.{{SITE_DOMAIN}}:80 {
	respond "cloudflared entry"
}
# END cloudflared
