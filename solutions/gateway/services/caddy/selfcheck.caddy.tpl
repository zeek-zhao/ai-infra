# BEGIN service: selfcheck（统一质检中心——零端口报告直出）
# selfcheck-reporter 周期写 /opt/ai-infra/reports/selfcheck/（容器内挂载目录）；
# /selfcheck/=目录浏览（file_server browse），/selfcheck/latest.html=最近一轮。
# 站点内 import 展开（services/*.caddy 字母序）——无监听端口（v3 零端口重构）
handle_path /selfcheck/* {
	root * /opt/ai-infra/reports/selfcheck
	file_server browse
}
# END service: selfcheck
