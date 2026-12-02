# Marvel iOS 截图测试提示词（2026-12-02）

背景：agent 没有真机/模拟器，UI 问题一直靠 wan 真机验收才发现。为此 wan 已（将）在 GitHub 网页手动添加工作流 `.github/workflows/screenshots.yml`（UI Screenshots：PR 时自动在 macos-15 模拟器 iPhone 16 Pro Max 上跑截图测试并上传 PNG artifact）。**你不要改任何 workflow 文件（也没有权限）；本提示词是让你补上该工作流依赖的 UI 测试 target。**

独立 PR，分支 `feat/screenshot-tests`，CI（现有构建）必须 success。

## 要求

1. 新建 UITest target：名称固定 **`MarvelChecklistUITests`**，测试类固定 **`ScreenshotTests`**——与工作流里的 `-only-testing:MarvelChecklistUITests/ScreenshotTests` 逐字一致，写错工作流就跑不起来。
2. 确保 scheme `MarvelChecklist` 的 Test action 包含该 target。
3. `ScreenshotTests` 逐屏截图，用 `XCTAttachment` 输出（lifetime 设 `.keepAlways`），附件名用页面名，至少覆盖：
   - `01-recommend`：推荐页（含热门电影网格，滚到电视剧区再加一张 `01b-recommend-tv`）
   - `02-search`：首页搜索「蜘蛛侠」的候选结果
   - `03-detail-local`：一个本地清单条目的详情页
   - `04-list-detail`：清单详情（观影顺序 + 筛选控件）
   - `05-topics`：专题页
   - `06-topic-detail`：一个专题详情
   - `07-watchlist`：我的片单（空状态也截，如实呈现）
   - `08-mine`：我的页
   点不到、数据没有、网络区加载不出来，就截当前状态并在 PR 里如实说明，**不要伪造截图、不要为了截图改数据**。
4. 等待用 expectation/XCTWaiter 等条件满足或超时，不要用固定 sleep 凑时长；热门/搜索等网络内容超时后截当前状态即可。
5. 不改 App 业务代码迁就测试；确需定位元素时可加 `accessibilityIdentifier` 这类无行为改动的标记，加了要在 PR 里逐个列明。
6. 合并后 UI Screenshots 工作流会在后续 PR 自动运行。你要在本 PR 里确认：工作流跑完后 artifact `ui-screenshots` 里有导出的 PNG（xcresulttool 导出成功）。导不出就如实报告卡在哪一步，不要声称已验证。若失败原因是工作流文件本身，写清需要的改动给 wan/Muse，不要自己改 workflow。

## 红线

同前：不动 storageKey 与存档互通格式、native-data.json 只由脚本生成、不动图标（能量核心 logo）、不引入第三方库/付费服务、不改 workflow 文件。
