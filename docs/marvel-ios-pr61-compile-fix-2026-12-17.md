# PR #61 编译修复任务书（2026-12-17）

## 背景

PR #61「fix: 全量检查高危项（B2/B3 + H2–H8）」分支 `trae/agent-fix-all-20261217`（commit 7394236）的截图检查已重跑，两个 job（screenshots / screenshots-ax3）均为 failure，同一编译错误，不是截图差异：

- `MarvelChecklist/HomeDetailView.swift:50:24: error: invalid redeclaration of 'detailLoading'`
- 原声明在 `HomeDetailView.swift:31:24`，两处均为 `@State private var detailLoading = false`
- 连带 `$detailLoading`、`_detailLoading` 重复声明，SwiftCompile 失败，exit code 65
- 运行：https://github.com/Howe198/marvel-ios/actions/runs/49854293575

## 要做的事

1. 在 PR #61 同一分支 `trae/agent-fix-all-20261217` 上修复：`HomeDetailView.swift` 里 `detailLoading` 只保留一处声明，删掉重复的那处。先确认两处声明的语义一致（都是详情加载状态）；若两处用途不同，改名区分并在 PR 评论说明，不要简单删掉有用途的一处。
2. 全仓扫一遍同类问题：本次 PR 改动的 24 个文件里，检查有没有其他重复声明/重复定义（同名 @State、重复函数、重复类型），有就一并修，没有就在 PR 评论写明已扫过。
3. 推送到同一分支更新 PR #61，不要新开 PR，不要直推 master。推送后截图检查会自动重跑。
4. 在 PR #61 评论里报告：删了哪一处、为什么保留另一处、全仓扫描结果、检查重跑结果。

## 红线

- 只修编译错误，不顺手改其他逻辑；B2/B3、H2–H8 的既有修复内容不动。
- 不内置任何真实配置链接/订阅链接（B3 删掉的默认订阅链接不要加回来）。
- 仓库当前 Public 是为了跑检查，合并出包后由 Muse 改回 Private，你不要改可见性；marvel-ios-dist 不要动。

## 验收

screenshots 与 screenshots-ax3 两个 check 均为 success，PR #61 可合并。之后 Muse 合并、出 p19 包、改回 Private。
