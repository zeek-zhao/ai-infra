# BEGIN service: devbox（G+D 组合——同网容器名解析反代；devbox 缺席=502 降级）
# 经 gateway 反代既有模式（不新增直连暴露）；容器内标签动态发现=dynamic 轨
handle /ttyd/* {
	reverse_proxy devbox-ssh:7681
}
handle /files/* {
	reverse_proxy devbox-ssh:8081
}
handle /files-sys/* {
	reverse_proxy devbox-ssh:8082
}
# END service: devbox
