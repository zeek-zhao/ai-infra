# Dockerfile.cli ★装满（需求方 2026-12-23：经典配置及插件都装上，不要少）

| 项 | 值 |
|---|---|
| FROM | core |
| 职责 | shell/编辑器效率套件（模板形式，runtime(devbox-base) 首启拷入用户 HOME） |
| 状态 | 待需求方核对 |

## zsh / oh-my-zsh（全插件）
- omz 本体 + 插件：git、zsh-syntax-highlighting、zsh-autosuggestions、fzf、z、extract、colored-man-pages、sudo、history、docker、timer、command-not-found、copypath、jsontools、colorize、web-search、themes（经典集全装）
- powerlevel10k / agnoster 主题模板

## vim（经典配置 + 插件全装）
- vim 全功能版（apt vim，非 tiny）
- vim-plug + 经典插件：NERDTree、fzf.vim、airline、ale、gitgutter、surround、commentary、auto-pairs、rainbow、vim-gitgutter、tagbar、ctags
- .vimrc 经典模板（行号/语法/搜索/缩进/鼠标）

## LazyVim（需求方确认加入）
- LazyVim starter 模板 + 依赖（node/ripgrep/fzf 已有；gcc Makefile 有）
- 独立模板目录，与经典 vim 配置并存（VIM_MODE 切换或用户自选）

## 单二进制工具
- yq（mikefarah，版本定版）、hadolint v2.14.0、allure 2.32.0、repo（TUNA，可 ARG 关）
