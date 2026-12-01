# 片单 iOS 第一批体验修复提示词（2026-12-01）

来源：用户真机体验后的微信反馈（Batch 1）+ 图标缺失修复。参照源：网页版在 Howe198/marvel-checklist-miniprogram 的 web/index.html（线上 https://marvel-checklist-miniprogram.pages.dev/），小程序源码在同仓库 marvel-checklist-miniprogram/ 目录。拿不准的行为一律以参照源源码为准，并在 PR 正文里写明对齐结论。

## 第 0 步：补 App 图标
按 docs/marvel-ios-appicon-fix-2026-12-01.md 执行（图标图已在 docs/appicon-1024.png）。独立 PR，分支 feat/appicon。

## 第 1 步：首页改造（参照网页版）
1. 顶部加搜索栏（搜索范围、结果呈现方式对齐网页版）。
2. 剧照完整显示：当前首页剧照被裁切显示不全，改为完整展示（保持比例，不裁切关键画面）。
3. 点开影片进入详情：显示影片信息（片名、年份、评分、简介等，以网页版详情口径为准），下方有「加入我的片单」按钮；已加入的显示已加入状态/可取消。
独立 PR，分支 feat/home-search-detail。

## 第 2 步：Tab 结构调整（参照小程序信息架构）
1. 「我的片单」tab 改为：用户已加入的待看影片列表（来自第 1 步的「加入我的片单」）。列表里可移除、可标记已看；标记已看与现有打卡数据口径一致（同一条目在清单里同步显示已看）。
2. 现在的 8 个清单从首页移入「专题」tab，与现有 5 个专题并列呈现（专题页结构在现有实现上扩展，不推翻重做）。
3. 待看清单的存储：小程序/网页版若有对应存储键或数据结构，严格对齐；若没有，新键名与数据格式必须在 PR 正文写明，且不得改动任何现有 storageKeys、不得影响存档导入导出互通（受影响时重跑与小程序 archive.js 的双向对拍并附结果）。
独立 PR，分支 feat/tab-watchlist。

## 第 3 步：专题必看/选看 + 打卡烟花（参照小程序）
1. 专题内的清单条目支持区分必看/选看：以小程序源码为准——若小程序是预置划分，照搬划分数据；若是用户可切换，做成可切换并持久化（键名在 PR 正文写明）。
2. 打卡勾选时加烟花特效：对齐小程序/网页版点开打卡的烟花效果，轻量原生实现（SwiftUI/Canvas 粒子即可），不引第三方库；特效不阻塞勾选操作，取消勾选不放特效。
独立 PR，分支 feat/topics-mustwatch-fireworks。

## 通用红线
- 一步一个 PR，分支名按上面写的；每个 PR 正文必须含：改动点清单、与参照源对齐的核对结论、自测结果。
- 不改 native-data.json 的生成方式（只能由 tools/export-data.mjs 生成）；不改已有 storageKeys 与打卡数据语义；已有用户的打卡记录在升级后必须原样保留。
- 不引后端、不引付费服务、不动 .github/workflows。
- CI（iOS Build）必须通过后再请求合并。

## 全部合并后的发布（固定流程，必须执行）
按 docs/ios-deploy-guide.md 第 1.1 节定版流程：
1. 源码仓库保持私有，先直接触发 iOS Build (unsigned IPA)；若被计费拦截，再临时改公开编译、编完立即改回私有。
2. 产物 IPA 上传 Howe198/marvel-ios-dist 发新 Release：tag p2，标题「片单 iOS 版 p2（图标+第一批体验修复）」。
3. 给出直链：https://github.com/Howe198/marvel-ios-dist/releases/download/p2/MarvelChecklist-unsigned.ipa
4. README 的真机验收清单按本批改动更新（图标、搜索、加入片单、我的片单、必看选看、烟花各至少一条）。
