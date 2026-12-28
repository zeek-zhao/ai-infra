- Gateway:
    - Homepage:
        icon: homepage.png
        href: https://home.{{SITE_DOMAIN}}:{{GW_HTTPS_PORT}}
        description: gateway 导航首页（服务门户）
    - 统一质检:
        icon: mdi-check-decagram
        href: /selfcheck/
        description: 统一质检中心（周期质检报告直出）
# v3-C：devbox 三卡（Web 终端/文件浏览/文件系统）静态卡移除——devbox 容器带
# ai-infra.service.* 标签在场时经动态发现自动出卡+路由（服务存在才呈现）；
# VPN 管理卡由 route-sync 按 vpn 组件启用态动态合成（关闭=零呈现）
