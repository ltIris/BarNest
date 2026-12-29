# BarNest 分享文案

## 中文标题

BarNest 2.0.1：免费开源的 macOS 27 菜单栏收纳工具，保留实时活动和原生播放

## 中文正文

菜单栏图标太多，于是自己用 Swift 和 AppKit 做了一个收纳工具：BarNest，现在免费开源了。

它可以把选中的第三方菜单栏图标收进工作台，同时让 macOS 原生实时活动和“播放中”继续留在菜单栏展示。系统组件仍由 macOS 管理，音乐 App 本身可以单独选择收纳，也能从工作台打开、隐藏或退出。

工作台中可以点击图标打开原应用菜单，或右键选择打开/激活、隐藏应用、退出、窗口位置和偏好设置。窗口位置提供半屏、四角、1/3、2/3、居中、最大化及恢复等预设。图标可以拖动排序，底部展示系统信息。

偏好设置支持搜索 App，通过开关逐个决定是否收纳，并拖动已合并列表调整顺序。也可以使用 `⌥⌘N` 开关工作台、`⌥⌘R` 恢复菜单栏图标。提供 DMG，下载后拖入“应用程序”即可安装，不需要 Xcode。

当前版本要求 Apple Silicon 和 macOS 27.0 及以上，1.0.0、2.0.0 和 2.0.1 均不支持 macOS 26 及更早系统。需要辅助功能和完全磁盘访问权限，安装包目前使用本地签名，尚未经过 Apple 公证。项目还在迭代，欢迎反馈兼容问题。

- 项目：[ltIris/BarNest](https://github.com/ltIris/BarNest)
- 下载：[BarNest 2.0.1](https://github.com/ltIris/BarNest/releases/tag/v2.0.1)
- 配图：[实际使用截图](assets/workbench-macos27.jpg)
- 功能截图：[工作台右键菜单](assets/workbench-actions.jpg) · [自选收纳与排序](assets/preferences.jpg)

## English title

BarNest: a free, open source macOS 27 menu bar organizer that keeps native Live Activities and Now Playing visible

## English post

I built BarNest with Swift and AppKit to collect third-party menu bar icons in a compact workbench while keeping native Live Activities and Now Playing in the system menu bar.

You can search for apps in Preferences, toggle collection and drag to reorder them. The workbench opens original app menus and offers a context menu for opening, hiding or quitting apps, window position presets and Preferences. Window presets include halves, corners, thirds, two thirds, center, maximize and restore. Music apps can be managed independently of the native playback item. Option–Command–N toggles the workbench, and Option–Command–R restores collected icons.

BarNest is free and open source under Apache 2.0. A DMG is available, so Xcode is not required for installation. It requires Apple Silicon and macOS 27.0 or later, Accessibility and Full Disk Access. The release is locally signed and has not been notarized by Apple. Compatibility feedback is welcome.

- Repository: [ltIris/BarNest](https://github.com/ltIris/BarNest)
- Download: [BarNest 2.0.1](https://github.com/ltIris/BarNest/releases/tag/v2.0.1)

## 分享时保持准确

- 把“第三方图标收纳后，系统实时活动和原生播放仍可展示”作为重点。
- 展示实际截图；系统组件是否出现取决于系统设置和当前活动。
- 写清 macOS 27 和 Apple Silicon 的使用范围，以及安装权限要求。
- 暂无性能对比数据，不宣称比其他工具更省电或更省内存。
