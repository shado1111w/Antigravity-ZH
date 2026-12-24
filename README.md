# Antigravity-ZH · macOS

用 Antigravity 桌面版自带的简体中文词库显示中文界面。保留原版应用和 Google 签名。仓库只包含脚本和文档，不分发客户端或词库。

## 快速开始

脚本适配 Antigravity 2.41.x、2.42.0、2.43.0 和 2.43.1 的语言初始化逻辑。需要使用 macOS 和 zsh，将原版安装在 `/Applications/Antigravity.app`，并确保 Xcode 或命令行工具提供了 `/usr/bin/python3`。

1. 下载并解压仓库，或用 Git 克隆。保留两个 `.command` 文件在同一目录。
2. 按 **⌘Q** 完全退出 Antigravity，双击 [一键开启中文.command](./一键开启中文.command)。
3. 以后直接打开原版即可。官方更新后，脚本会在下次启动时读取新版资源。

**从旧版脚本升级** 时，请重新运行一次新版开启脚本，以更新本机安装的 `local-ui.py`。可在仓库目录运行 `./一键开启中文.command --check` 检查当前客户端是否兼容。脚本默认使用简体中文，已在设置中保存的语言优先。

**恢复默认语言** 时，按 **⌘Q** 退出客户端，双击 [恢复原版.command](./恢复原版.command)，再打开原版。

## 工作原理

安装脚本向 `~/.zlogin` 添加可移除的配置段。原版读取登录环境时，Python 在内存中启用中文，通过 `AGY_DEV_UI_URL` 提供本机界面资源。服务只监听 `127.0.0.1` 的随机端口，随客户端退出。

```mermaid
flowchart TD
    A["启动原版 Antigravity"] --> B["主进程启动 zsh，读取 ~/.zlogin"]
    B --> C{"环境读取标记为 1、未指定界面地址<br/>且 local-ui.py 可读？"}
    C -->|否| D["保留原有环境，按原配置启动"]
    C -->|是| E["Python 校验父进程路径、Google 签名和内置资源"]
    E -->|校验失败| D
    E -->|校验通过| F["在内存中修改 main.js<br/>启用国际化并指定 zh-CN"]
    F --> G{"本机资源服务是否按时就绪？"}
    G -->|失败或超时| D
    G -->|是| H["~/.zlogin 将本机地址导出为 AGY_DEV_UI_URL"]
    H --> I["主进程读取环境变量并启动 language_server"]
    I --> J["从本机服务加载 main.js 和 i18n/zh-CN.json"]
    J --> K["原版窗口显示简体中文"]
    K -->|主进程退出| L["Python 关闭本机资源服务"]
```

这是非官方工具。客户端升级可能改变资源结构，部分菜单和文案仍可能显示英文。

语言开关实现参考 [a3974892-cmd/Antigravity-ZH](https://github.com/a3974892-cmd/Antigravity-ZH)。

## 友情链接

[LINUX DO 社区](https://linux.do/)
