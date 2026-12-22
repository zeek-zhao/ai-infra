# BEGIN vpn (upstream)
# vpn 形态②：独立上游代理组件（选型提案 sing-box，待需求方定夺）入口
http://vpn.{{SITE_DOMAIN}}:80 {
	reverse_proxy {{VPN_UPSTREAM}}
}
# END vpn
