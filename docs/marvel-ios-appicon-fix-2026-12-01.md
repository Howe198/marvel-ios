# 片单 iOS 修复提示词：补 App 图标（2026-12-01）

## 背景
MarvelChecklist 工程从未配置 App 图标：源码目录没有 Assets.xcassets，装机后主屏幕显示的是系统默认模板图标。图标图已由用户选定，就是本仓库 `docs/appicon-1024.png`（1024×1024、满版、无透明通道，米白底 + 胶片齿孔环 + 深灰对勾），不要重新设计、不要改图。

## 任务（只做这一件事）
1. 新建 `MarvelChecklist/Assets.xcassets`，内含 `AppIcon.appiconset`，把 `docs/appicon-1024.png` 作为 1024×1024 universal 图标放入（文件名可为 AppIcon1024.png），Contents.json 按规范写。
2. 确认工程设置里 `ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon`（没有就补上），且 Assets.xcassets 已加入 App target 的 Resources。
3. 开一个 PR（分支名 `feat/appicon`），标题「补 App 图标」，正文写清改了哪些文件。

## 红线
- 只加图标资源与必要的工程引用，不改任何 Swift 代码、数据文件（native-data.json 等）、UserDefaults 键名和现有功能行为。
- 不动 .github/workflows（已知 workflow 权限限制，不要尝试）。

## 合并后的发布（固定流程，必须执行）
按 docs/ios-deploy-guide.md 第 1.1 节的定版流程出包：
1. 源码仓库保持私有先直接触发 iOS Build (unsigned IPA) 编译；若被计费拦截，再临时改公开编译、编完立即改回私有。
2. 产物 IPA 上传到 Howe198/marvel-ios-dist 发新 Release，tag 用 p2，标题「片单 iOS 版 p2（补图标）」。
3. 给出 IPA 直链，格式 https://github.com/Howe198/marvel-ios-dist/releases/download/p2/MarvelChecklist-unsigned.ipa

## 验收标准
- CI 编译通过；装机后主屏幕图标为新图（用户真机确认）。
- App 名称、数据与功能与上一版完全一致，覆盖安装不丢打卡数据。
