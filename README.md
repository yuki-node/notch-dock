# NotchDock

NotchDock 是一个 macOS 菜单栏应用。点击刘海右侧的抽屉图标，可以查看被遮挡的菜单栏项目。左键点按项目会触发其默认操作，右键或 Control 点按会尝试打开该应用自己的菜单。顶栏空间被占满时，NotchDock 会尝试为入口重新申请原生菜单栏位置。

## 安装

[下载 NotchDock 1.6 DMG](https://github.com/yuki-node/notch-dock/raw/refs/heads/main/dist/NotchDock-1.6.dmg)。支持 macOS 14 及以上版本，安装包包含 Apple 芯片和 Intel 两种架构。

1. 打开 DMG，将左侧的 NotchDock 拖入右侧的 Applications，然后从「应用程序」启动。
2. 点击顶栏的抽屉图标，按提示到「系统设置 → 隐私与安全性 → 辅助功能」开启 NotchDock。
3. 默认显示被遮挡的项目。选择「全部」可以查看当前屏幕的其他菜单栏项目。

右键顶栏的 **NotchDock 图标** 可以设置「登录时打开」。如需在面板中显示应用原本的菜单栏图案，可开启「显示原始菜单栏图标」，并按系统提示授予屏幕录制权限。

当前安装包使用本地签名，未经 Apple 公证。升级后，macOS 可能要求重新授权辅助功能。

## 从源码打包

在 macOS 上安装 Xcode Command Line Tools，然后在已登录 Finder 的图形桌面会话中运行：

```sh
./scripts/package.sh
```

脚本使用 Swift、AppKit 和 SwiftUI 构建通用应用，并在 `dist/` 下生成对应版本的 DMG。Finder 用于保存安装窗口的图标位置。
