# 我的片单 · iOS 原生端

SwiftUI 原生实现，**不再用 WKWebView 壳**。数据来自小程序源码导出的 `AppData/native-data.json`，
不上架 App Store，个人自用，免费签名 7 天。

## 现状（2026-12-01）

| 模块 | 状态 |
|---|---|
| 片单首页（8 个清单概览 + 进度） | 已移植 |
| 清单详情（分档分组、封面、豆瓣分、勾选打卡） | 已移植 |
| 打卡持久化（UserDefaults，键名沿用小程序） | 已移植 |
| 专题（漫威 / 星战 / 年度榜 / 艾美 / Apple TV+） | 已移植（2026-12-01） |
| 我的（统计 / 本月小结 / 徽章 / 存档导入导出 / 关于） | 已移植（2026-12-01） |
| 存档与小程序互通（导入导出同一格式） | **已实现**（2026-12-01） |
| 推荐（豆瓣热门 / 热评） | 已移植（2026-12-01） |
| 首页搜索 + 影片详情 + 加入我的片单 | 已移植（2026-12-01，p2） |
| 我的片单 tab（待看 / 移除 / 标记已看） | 已移植（2026-12-01，p2） |
| 必看 / 选看（预置划分） + 打卡烟花 | 已移植（2026-12-01，p2） |
| 新建清单（自建多份片单） | 未移植（只有一份「我的片单」） |

四个 tab 全部去占位。专题与清单共用同一份打卡状态（同一 `(storageKey, 条目 id)`），
在专题里勾的，回清单详情就是同一条已勾。

## 目录

```
MarvelChecklist/
  MarvelChecklistApp.swift   入口 + 四个 tab
  Models.swift               JSON 数据模型（含专题）
  Library.swift              数据加载、打卡状态、统计、徽章、封面缓存
  Archive.swift              存档格式 / 清洗 / 合并（与小程序互通）
  ShelfView.swift            片单首页（完整浏览入口）
  ListDetailView.swift       清单详情
  ItemRowView.swift          条目卡片（清单与专题共用）
  TopicsView.swift           专题目录页
  TopicDetailView.swift      专题二级页（多子清单）
  WatchlistView.swift        我的片单（待看 / 移除 / 标记已看 + 搜索）
  HomeDetailView.swift       影片详情（含「加入我的片单」）
  WatchlistStore.swift       我的片单存储（复用 mcu_movies_v1）
  Fireworks.swift            打卡烟花（Canvas 粒子）
  MineView.swift             我的
  AboutView.swift            关于 / 隐私说明
  HotView.swift              推荐（热门 + 热评）
  DoubanClient.swift         豆瓣直连客户端
  HotCache.swift             热门池本地暂存（3 天）
  Theme.swift                色板
AppData/
  native-data.json           8 清单 / 337 条 + 5 专题 / 297 条（产物，别手改）
  img/                       501 张封面
  images/                    专题插画图标
tools/
  export-data.mjs            从小程序源码导出上面的 JSON
  verify-data.mjs            CI 校验（条目 / 封面 / 专题 / 旧壳）
  check-topic-math.mjs       专题进度与小程序对拍
  check-archive.mjs          存档双向互通对拍
  check-mine-math.mjs        统计 / 连续打卡 / 徽章对拍
  check-hot-api.mjs          豆瓣接口口径（--offline 可只验解析）
  check-search-api.mjs       搜索边界 + suggest/rexxar 详情
  check-tiers-fireworks.mjs  必看/选看划分 + 烟花触发条件
docs/ios-deploy-guide.md     云编译 + 免费签名装机流程
```

## 数据怎么来

数据不手抄。改了小程序的数据后：

```bash
node tools/export-data.mjs                 # 默认读 ../marvel-checklist/marvel-checklist-miniprogram
node tools/export-data.mjs --mp <目录>      # 或指定路径
```

脚本用 `global.wx` 打桩的方式直接 `require` 小程序的 `utils/lists.js` / `utils/topics.js` /
`utils/topics-data.js`，导出条目、清单元信息、专题结构与本地封面映射。
**这一步在 Windows 上做，CI 只校验产物。**

改完数据先跑一遍口径自测（Windows 上能跑，不需要 Xcode）：

```bash
node tools/verify-data.mjs
node tools/check-topic-math.mjs --mp <小程序目录>
node tools/check-archive.mjs    --mp <小程序目录>
node tools/check-mine-math.mjs  --mp <小程序目录>
node tools/check-hot-api.mjs --offline     # 不带 --offline 会真打豆瓣
```

## 怎么编译装机

见 `docs/ios-deploy-guide.md`。要点：**源码仓库平时私有**，编译前临时改公开（私有仓库的 macOS runner 会被计费拦下），
Actions 手动 Run workflow，产物上传到公开的 `Howe198/marvel-ios-dist` 再发链接，最后改回私有。
IPA 用 iloader 线装 / SideStore 无线装。

## 装机后验收清单（p2 · 2026-12-01）

> 这一版是「第一批体验修复」之后的结构：tab = 推荐 / 我的片单 / 专题 / 我的。
> 安装包：`p2`（见 `Howe198/marvel-ios-dist` 的 Release）。

**图标**

1. 主屏幕图标是米白底 + 胶片齿孔环 + 深灰对勾那张（不再是系统默认模板）。
2. 覆盖安装后 App 名称仍是「我的片单」，打卡数据不丢。

**搜索**

1. 「我的片单」tab 顶部有搜索框；输入「沙丘」停顿约 0.4 秒出候选（最多 6 条，带年份）。
2. 输入**单个字**、粘一条 `https://` 链接、或带书名号 `《》`，都**不出**候选。

**加入片单**

1. 搜「沙丘」→ 点第一条进详情：封面、简介、片长、豆瓣分都在。
2. 点「加入我的片单」→ 按钮变「已加入我的片单 · 点此移除」；再点一次就移除。

**我的片单**

1. tab 里能看到刚加入的片；点圆圈变已看 → 「专题 → 我的片单」清单里同一条也是已看，「我的」里看完数 +1。
2. 点 ✕ → 弹「从我的片单移除？」→ 确认后消失；再搜同一部加回来，**不是**已看状态。

**专题（8 个清单已并入）**

1. 「专题」tab：5 张专题卡在上、「全部清单」8 张卡在下；点清单卡进清单详情。
2. 漫威专题卡显示「必看 X / 13 · 距上映还有 N 天」；进 endgame 勾一条也在 beginner 里的，
   回专题目录进度 +1，进 beginner 同一条也已勾。
3. 「我的片单」那张清单卡显示真实条目数（不是 0 / 0）。

**必看 / 选看**

1. 进 endgame / beginner：条目分「必看」「选看」两段，13 / 27 与 35 / 27。
2. 进星战清单：两段叫「主线」「衍生」，9 / 15（不是「必看/选看」）。

**烟花**

1. 勾一条 → 屏幕中上方依次炸开三朵（左 1/4、右 1/4、中间），有闪光与下落；**不卡、能连点**。
2. **取消**勾选 → 不放烟花。
3. 系统「减弱动态效果」打开后 → 不放烟花，勾选照常。

**存档互通**

1. 我的 → 导出存档 → JSON 里 `lists.mcu_movies_v1.items` 有你自建的片，`lists.mcu_endgame_v1.done` 是 `{id: 时间戳}`。
2. 小程序导出 → 这里导入（合并 / 覆盖）→ 勾选与自建片单都回来；非本应用的 JSON 会被拒且本机数据不变。

## 已知限制

- **本地没有 Mac**：Windows 上无法执行 `xcodebuild`，编译正确性只能由 CI 证明。CI 通过 = 能编译，不等于功能验证。
- **界面未经真机验证**：四个 tab 的界面都只过了编译与代码审读，还没有人在 iPhone 上逐页看过；
  上面的验收清单就是补这一课的。
- **CI 校验口径尚未接进 workflow**：`.github/workflows/**` 需要 `workflow` token scope，
  当前账号只有 `repo` scope，`node tools/verify-data.mjs` 这一步推不进 workflow；构建时跑的仍是
  `itemCount >= 300` + 封面 >= 300 两条旧断言。数据口径的自测要手动跑（命令见上）。
- **新建清单 / 添加影片未实现**：`movies` 清单在源数据里是空的（用户自建），原生端只显示空态；
  也因此推荐页不提供小程序里的「加入待看」按钮。
- **备注 / 彩蛋 / 逐集勾选没有编辑入口**：「我的」页的笔记数固定显示「—」、彩蛋徽章恒为灰 ——
  宁可显示未获得，也不假装点亮。导入的小程序存档里的 `eps` / `sting` 会原样保留并参与统计与回导。
