import XCTest

/* AX3 档位截图：验证 Dynamic Type 放大后布局没破。
 *
 * 与 ScreenshotTests 的区别：那个跑默认档位（large），这个跑 AX3
 * （`xcrun simctl ui booted content_size accessibility-extra-large`）。
 * 档位由工作流切换，不由测试代码切 —— 测试代码改不了模拟器的系统设置。
 *
 * 只截关键页面，不重复 ScreenshotTests 的 13 屏全量：AX 档位要看的不是
 * 「每页都截」，而是「有固定 frame / lineLimit 的页面有没有截断重叠」。
 * 附件名以 ax3- 开头，导出后与默认档位的图不会混。
 *
 * 不改 ScreenshotTests.swift 的任何一行断言逻辑。
 */
final class DynamicTypeScreenshots: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testAX3Tour() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-seed"]
        app.launch()

        // 01 推荐页（首屏）：等热门内容或加载态稳定再截（与默认档位同一等待口径）
        _ = wait(app.tabBars.firstMatch, 15)
        _ = wait(app.staticTexts["最近热门电影"], 15)
        settle(1)
        shot(app, "ax3-01-recommend")

        // 07 我的片单：行内打卡圆圈 + 移除按钮 + 片名两行，是本档最该看的页面之一
        app.tabBars.buttons["我的片单"].tap()
        _ = wait(app.navigationBars["我的片单"], 6)
        settle(1)
        shot(app, "ax3-07-watchlist")

        // 05 专题：大行「理由 + 简介」与 hero 标题
        app.tabBars.buttons["专题"].tap()
        _ = wait(app.navigationBars["专题"], 6)
        settle(1)
        shot(app, "ax3-05-topics")

        // 08 我的：统计卡与设置行（左右两列文字最容易挤）
        app.tabBars.buttons["我的"].tap()
        _ = wait(app.navigationBars["我的"], 6)
        settle(1)
        shot(app, "ax3-08-mine")

        // 09 点播：搜索框胶囊 + 网格
        app.tabBars.buttons["点播"].tap()
        _ = wait(app.navigationBars["点播"], 6)
        settle(1)
        shot(app, "ax3-09-vod")
    }

    /* 详情页巡游（2026-12-08 补）。
     *
     * 为什么单独一个方法：`testAX3Tour()` 只截 5 个 tab 顶层页，**都不含 ItemRowView 的行** ——
     * 清单详情（小行）与专题详情（大行）才用到它。B 档批次 1 改的就是 ItemRowView，
     * 顶层页截图验证不到；批次 2–6 改的 WatchlistView / ListDetailView / HomeDetailView /
     * VodTabView 同样都在二级页以下，每批都要靠这里验收。
     *
     * 单独方法而不是往 testAX3Tour 里插：详情页导航在 AX3 下万一卡住或找不到元素，
     * 不该连累已经验证过的 5 张顶层页。
     *
     * 导航路径照抄 ScreenshotTests（默认档位已验证可用），不发明新走法。
     * 找不到元素就截 `-unavailable` 如实标注，不伪造、不 mock、不改业务数据。 */
    func testAX3DetailPages() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-seed"]
        app.launch()

        _ = wait(app.tabBars.firstMatch, 15)
        _ = wait(app.staticTexts["最近热门电影"], 15)
        settle(1)

        // 04 清单详情（ItemRowView 小行）：专题 tab 里往下滚到「全部清单」，点 endgame 那张卡
        app.tabBars.buttons["专题"].tap()
        _ = wait(app.navigationBars["专题"], 6)
        settle(1)

        let endgame = app.staticTexts["终局之战往后 · 追到《毁灭之日》"]
        /* AX3 下卡片更高、每屏装得更少，8 次上滑不一定够；给到 14 次，够就 break。 */
        for _ in 0..<14 {
            if endgame.exists { break }
            app.swipeUp()
        }
        if endgame.exists {
            endgame.tap()
            _ = wait(app.navigationBars.firstMatch, 6)
            settle(0.6)          // 推送转场没有可断言的完成信号，等它走完再拍，免得拍到中间帧
            shot(app, "ax3-04-list-detail")
            app.navigationBars.buttons.element(boundBy: 0).tap()
            _ = wait(app.navigationBars["专题"], 6)
        } else {
            shot(app, "ax3-04-list-detail-unavailable")
        }

        // 回顶部，准备进专题二级页
        for _ in 0..<14 { app.swipeDown() }

        // 06 专题二级页 → 06b 专题里的影片行（ItemRowView 大行）→ 06c 简介展开态
        let marvel = app.staticTexts["漫威专题"]
        if marvel.waitForExistence(timeout: 6) {
            marvel.tap()
            _ = wait(app.navigationBars["漫威专题"], 6)
            settle(0.6)
            shot(app, "ax3-06-topic-detail")

            /* 入口卡带 topic-entry-N 标识，不按片名文字找（AX3 下片名可能被截断成不同串）。 */
            let firstEntry = app.descendants(matching: .any)["topic-entry-0"]
            if firstEntry.waitForExistence(timeout: 4) {
                firstEntry.tap()
                _ = wait(app.navigationBars.firstMatch, 6)
                settle(0.6)
                shot(app, "ax3-06b-topic-list")

                /* 大行的「展开」：点开看简介全文在 AX3 下有没有撑破卡片。
                 * 该条没有简介就如实标 unavailable。 */
                let toggle = app.buttons["intro-toggle"].firstMatch
                if toggle.waitForExistence(timeout: 4) {
                    toggle.tap()
                    settle(0.4)
                    shot(app, "ax3-06c-topic-intro-open")
                } else {
                    shot(app, "ax3-06c-topic-intro-unavailable")
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
                _ = wait(app.navigationBars["漫威专题"], 6)
            } else {
                shot(app, "ax3-06b-topic-list-unavailable")
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            _ = wait(app.navigationBars["专题"], 6)
        } else {
            shot(app, "ax3-06-topic-detail-unavailable")
        }
    }

    /* 数据驱动页巡游（2026-12-09 补，B 档验收基建）。
     *
     * 为什么单独一个方法：本批起 UI 测试带数据 seed（启动参数 -uitest-seed），
     * 「我的片单」非空之后才有剧集详情与逐集面板可看；搜索候选仍依赖真实豆瓣接口。
     * 与 testAX3DetailPages 同一取舍：新导航万一卡住，不连累已验证的 5 张顶层页。
     * 导航与等待口径照抄默认档位那份已有的走法（搜索候选 / 失败横幅的等待顺序），
     * 不发明新走法；找不到页面就截 `-unavailable` 如实标注，不伪造、不 mock。
     * 搜索放最后：键盘弹出会挡住 TabBar。 */
    func testAX3DataPages() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-seed"]
        app.launch()

        _ = wait(app.tabBars.firstMatch, 15)
        settle(0.6)

        // 10 我的片单 → 剧集详情（HomeDetailView 的剧集形态）
        app.tabBars.buttons["我的片单"].tap()
        _ = wait(app.navigationBars["我的片单"], 6)
        settle(0.6)

        /* seed 的固定 id 保证这个详情入口存在（watch-detail-link-<entry.id>）。 */
        let seriesLink = app.descendants(matching: .any)["watch-detail-link-seed-series-1"]
        if seriesLink.waitForExistence(timeout: 6) {
            seriesLink.tap()
            _ = wait(app.navigationBars.firstMatch, 6)
            settle(0.6)
            shot(app, "ax3-10-home-detail-series")

            /* 11 逐集面板：按现有可见文案定位（「逐集打卡」标题 + 集号按钮），不新增 identifier。 */
            let panelTitle = app.staticTexts["逐集打卡"]
            if panelTitle.waitForExistence(timeout: 4) {
                for _ in 0..<4 where !panelTitle.isHittable { app.swipeUp() }
                let firstEp = app.buttons.matching(NSPredicate(format: "label == '1'")).firstMatch
                if firstEp.exists && firstEp.isHittable {
                    firstEp.tap()
                    settle(0.4)
                }
                shot(app, "ax3-11-episode-panel")
            } else {
                shot(app, "ax3-11-episode-panel-unavailable")
            }

            app.navigationBars.buttons.element(boundBy: 0).tap()
            _ = wait(app.navigationBars["我的片单"], 6)
        } else {
            shot(app, "ax3-10-home-detail-series-unavailable")
        }

        // 02 首页搜索（蜘蛛侠）：真实接口，命中 / 失败 / 超时三种态都如实截
        app.tabBars.buttons["推荐"].tap()
        _ = wait(app.navigationBars["推荐"], 6)
        settle(0.6)

        let field = app.textFields["home-search-field"]
        if field.waitForExistence(timeout: 8) {
            field.tap()
            field.typeText("蜘蛛侠")
            // 等「候选容器」或「失败重试」出现，不拿热门池里的同名海报当候选
            let box = app.descendants(matching: .any)["search-suggestions"]
            let failed = app.descendants(matching: .any)["search-failed"]
            if wait(box, 15) {
                settle(0.4)
                shot(app, "ax3-02-search")
            } else if wait(failed, 3) {
                shot(app, "ax3-02-search-failed")
            } else {
                shot(app, "ax3-02-search-timeout")
            }
        } else {
            shot(app, "ax3-02-search-field-missing")
        }
    }

    // MARK: - 工具（与 ScreenshotTests 同一口径，各文件自持，不跨文件依赖）

    /// 条件等待：元素已存在直接返回，否则等 predicate，不用固定 sleep。
    private func wait(_ element: XCUIElement, _ timeout: TimeInterval) -> Bool {
        if element.exists { return true }
        let exp = expectation(for: NSPredicate(format: "exists == true"), evaluatedWith: element)
        return XCTWaiter().wait(for: [exp], timeout: timeout) == .completed
    }

    /// 等转场动画走完。系统没给「动画结束」这类可断言的信号，只能给一个短固定等待，
    /// 仅用于截图前。不改任何界面行为。
    private func settle(_ seconds: TimeInterval) {
        let exp = expectation(description: "settle")
        XCTWaiter().wait(for: [exp], timeout: seconds)   // 期望不会 fulfill，就是纯粹的等待
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}