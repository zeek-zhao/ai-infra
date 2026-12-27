- Gateway:
    - Homepage:
        icon: homepage.png
        href: https://home.{{SITE_DOMAIN}}:{{GW_HTTPS_PORT}}
        description: gateway 导航首页（服务门户）
    - 统一质检:
        icon: mdi-check-decagram
        href: /selfcheck/
        description: 统一质检中心（触发全量自检并查看报告）
    - Web 终端:
        icon: mdi-console
        href: /ttyd/
        description: devbox Web 终端（经 gateway 反代）
    - 文件浏览:
        icon: mdi-folder
        href: /files/
        description: FileBrowser 数据视图（经 gateway 反代）
    - 文件系统:
        icon: mdi-folder-lock
        href: /files-sys/
        description: FileBrowser 系统视图只读（经 gateway 反代）
