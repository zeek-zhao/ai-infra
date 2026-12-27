# BEGIN service: vpn（VPN 管理页——零端口报告直出）
# vpn-reporter 周期写 /opt/ai-infra/reports/vpn/（容器内挂载目录）；/vpn/=管理页
# （index.html：组件开关/状态表+认证与连接二维码 SVG）。仅 vpn 组件启用时由
# gateway.sh 渲染本片段（文件存在性=呈现开关；关闭=零呈现/零路由）
handle_path /vpn/* {
	root * /opt/ai-infra/reports/vpn
	file_server
}
# END service: vpn
