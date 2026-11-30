# 我的片单 · iOS 原生端

SwiftUI 原生实现，**不再用 WKWebView 壳**。数据来自小程序源码导出的 `AppData/native-data.json`，
不上架 App Store，个人自用，免费签名 7 天。

## 现状（2026-11-30）

| 模块 | 状态 |
|---|---|
| 片单首页（8 个清单概览 + 进度） | 已移植 |
| 清单详情（分档分组、封面、豆瓣分、勾选打卡） | 已移植 |
| 打卡持久化（UserDefaults，键名沿用小程序） | 已移植 |
| 推荐（热门 / 热评） | 未移植，占位 |
| 专题（漫威 / 星战 / 年度榜 / 艾美 / Apple TV） | 未移植，占位 |
| 我的（徽章、统计、存档导入导出） | 未移植，占位 |

## 目录

```
MarvelChecklist/
  MarvelChecklistApp.swift   入口 + 四个 tab
  Models.swift               JSON 数据模型
  Library.swift              数据加载、打卡状态、封面缓存
  ShelfView.swift            片单首页
  ListDetailView.swift       清单详情
  Theme.swift                色板
AppData/
  native-data.json           8 清单 / 337 条（产物，别手改）
  img/                       501 张封面
tools/export-data.mjs        从小程序源码导出上面的 JSON
docs/ios-deploy-guide.md     云编译 + 免费签名装机流程
```

## 数据怎么来

数据不手抄。改了小程序的数据后：

```bash
node tools/export-data.mjs                 # 默认读 ../marvel-checklist/marvel-checklist-miniprogram
node tools/export-data.mjs --mp <目录>      # 或指定路径
```

脚本用 `global.wx` 打桩的方式直接 `require` 小程序的 `utils/lists.js`，导出条目、清单元信息、
本地封面映射。**这一步在 Windows 上做，CI 只校验产物**（条目 ≥300、封面 ≥300 张）。

## 怎么编译装机

见 `docs/ios-deploy-guide.md`。要点：**源码仓库平时私有**，编译前临时改公开（私有仓库的 macOS runner 会被计费拦下），
Actions 手动 Run workflow，产物上传到公开的 `Howe198/marvel-ios-dist` 再发链接，最后改回私有。
IPA 用 iloader 线装 / SideStore 无线装。

## 已知限制

- **本地没有 Mac**：Windows 上无法执行 `xcodebuild`，编译正确性只能由 CI 证明。CI 通过 = 能编译，不等于功能验证。
- **界面未经真机验证**：首版原生界面只过了编译，还没人在 iPhone 上看过。
- **与小程序数据不通**：打卡存在 UserDefaults，小程序存在 wx storage，中间没有桥；存档互通还没做。
- **新建清单 / 添加影片未实现**：`movies` 清单在源数据里是空的（用户自建），原生端只显示空态，不提供入口。
