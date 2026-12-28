# BEGIN service: logs（全量日志直出——output/logs 挂载 /var/log/gateway）
handle_path /logs/* {
	root * /var/log/gateway
	file_server browse
}
# END service: logs
