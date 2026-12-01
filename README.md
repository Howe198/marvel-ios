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
| 新建清单 / 添加影片 | 未移植（`movies` 清单只显示空态） |

四个 tab 全部去占位。专题与清单共用同一份打卡状态（同一 `(storageKey, 条目 id)`），
在专题里勾的，回清单详情就是同一条已勾。

## 目录

```
MarvelChecklist/
  MarvelChecklistApp.swift   入口 + 四个 tab
  Models.swift               JSON 数据模型（含专题）
  Library.swift              数据加载、打卡状态、统计、徽章、封面缓存
  Archive.swift              存档格式 / 清洗 / 合并（与小程序互通）
  ShelfView.swift            片单首页
  ListDetailView.swift       清单详情
  ItemRowView.swift          条目卡片（清单与专题共用）
  TopicsView.swift           专题目录页
  TopicDetailView.swift      专题二级页（多子清单）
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

## 装机后验收清单（每模块 2–3 点）

**片单**

1. 首页 8 个清单都在，进度条与 `已看 N / M` 跟着勾选变化；「我的追片清单」显示空态而不是报错。
2. 进任意清单勾一条，杀进程重开仍在（UserDefaults 持久化）。

**专题**

1. 五张专题卡都在；「星球大战」点进去**直接**是清单，不出现只有一个入口的二级页。
2. 漫威专题卡显示「必看 X / 13 · 距上映还有 N 天」；进 endgame 勾一条在 beginner 里的片，
   回专题目录进度 +1，进 beginner 同一条也已勾。

**我的**

1. 六项统计与清单实勾数量对得上；影片数 ≤ 297（重叠的 40 部只算一次）。
2. 导出存档 → 系统分享 → 存到「文件」，打开 JSON 确认 `app` 是 `marvel-checklist`、
   `lists` 的键是 `mcu_endgame_v1` 这类。
3. 把小程序导出的 JSON 通过「文件」导入 → 合并 → 回片单看到勾选；再导一个非本应用的 JSON，
   应报「不是「我的片单」的备份文件」且本机数据不变。

**推荐**

1. 正常网络下两个板块各出海报，小标题可切换，「更新于 HH:MM」出现。
2. 飞行模式冷启动进推荐：不崩溃、不白屏、不永久转圈，看到「热门没连上 · 点此重试」或上次缓存 +
   「没拉到最新的」；关掉飞行模式点重试，数据回来。
3. 展开更多看到的是同一批的延续（不是重新洗过的一批）；热评取不到时写「短评没取到」。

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
