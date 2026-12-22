{
	admin off
}

# 纯局域网基线（全关默认）：仅健康自述入口
:80 {
	respond "ai-infra gateway"
}
