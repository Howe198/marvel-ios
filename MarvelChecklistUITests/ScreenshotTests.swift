import XCTest
import UIKit

/* 逐屏截图（UI Screenshots 工作流用）。
 *
 * 约束：
 *   · 不为了截图改业务数据，也不 mock 网络；网络区加载不出来就截当前状态。
 *   · 等待一律用 expectation / XCTWaiter 等条件，不用固定 sleep 凑时长。
 *   · 附件名即页面名，lifetime = .keepAlways，xcresulttool 导出后就是 PNG 文件名。
 *   · 新增的可定位标记只有首页搜索框（home-search-field）与热门板块网格
 *     （hot-grid-movie / hot-grid-tv），不改任何行为；其余都按现有可见文案定位。
 */
final class ScreenshotTests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = true
    }

    func testScreenshotTour() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-seed"]
        app.launch()

        // 01 推荐页（首屏）：等热门内容真的出来再截；网络超时就截加载态
        _ = wait(app.tabBars.firstMatch, 15)
        _ = wait(app.staticTexts["最近热门电影"], 15)
        let hotMore = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '展开更多'")).firstMatch
        _ = wait(hotMore, 12)
        shot(app, "01-recommend")

        // 01b 滚到电视剧区；热门接口失败就停在当前状态，不伪造
        if wait(app.staticTexts["最近热门电影"], 12) {
            /* 第五批第 1 步起网格卡片变 2:3，「最近热门电视剧」这个标题在首屏底部
             * 也会 exists；不能再拿「标题存在」当「已经滚到了」的判据（会截出两张一样的图）。
             * 固定上滑两次再看。 */
            app.swipeUp()
            app.swipeUp()
            if app.staticTexts["最近热门电视剧"].exists {
                let tvMore = app.buttons.matching(NSPredicate(format: "label BEGINSWITH '展开更多'")).firstMatch
                _ = wait(tvMore, 8)
                shot(app, "01b-recommend-tv")
            } else {
                shot(app, "01b-recommend-tv-unavailable")
            }
        } else {
            shot(app, "01b-recommend-network-timeout")
        }

        // 回顶部，准备本地详情与搜索
        for _ in 0..<10 { app.swipeDown() }
        _ = wait(app.staticTexts["最近热门电影"], 3)

        // 03 本地详情：热门池按片名匹配本地清单，命中时详情页有「标记已看」。
        // 不能保证这几个片一定在当天热门里；命中就截，命不中就截当前状态并如实说明。
        var gotLocalDetail = false
        let localTitles = ["南京照相馆", "哪吒之魔童闹海", "浪浪山小妖怪", "捕风追影"]
        /* 「热评」卡也按片名渲染 movie.pool 前 6 条，同一片名会在页面出现两次。
         * 这里只查热门电影板块的网格，点的仍是原来那张热片卡。 */
        let movieGrid = app.descendants(matching: .any)["hot-grid-movie"]
        for title in localTitles {
            let card = movieGrid.staticTexts[title]
            guard card.exists else { continue }
            card.tap()
            _ = wait(app.navigationBars.firstMatch, 6)
            let mark = app.buttons["标记已看"]
            let unmark = app.buttons["取消已看"]
            if mark.waitForExistence(timeout: 2) || unmark.waitForExistence(timeout: 1) {
                shot(app, "03-detail-local")
                gotLocalDetail = true
            } else {
                shot(app, "03-detail-hot")
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
            break
        }
        if !gotLocalDetail {
            shot(app, "03-detail-local-unavailable")
        }

        // 05 专题页（先走不依赖键盘的页面，搜索放最后，避免键盘挡住 TabBar）
        app.tabBars.buttons["专题"].tap()
        _ = wait(app.navigationBars["专题"], 6)
        shot(app, "05-topics")

        // 04 清单详情（滚到「全部清单」，点 endgame 那张卡）
        let endgame = app.staticTexts["终局之战往后 · 追到《毁灭之日》"]
        for _ in 0..<8 {
            if endgame.exists { break }
            app.swipeUp()
        }
        if endgame.exists {
            endgame.tap()
            _ = wait(app.navigationBars.firstMatch, 6)
            shot(app, "04-list-detail")

            /* 03-detail-local：从清单行尾的「详情」进本地条目详情 —— 第五批第 3 步补的那条路，
             * 也是 wan 之前从专题 / 清单进不到逐集面板的那条。进得去才截，进不去如实标。 */
            let links = app.descendants(matching: .any).matching(identifier: "item-detail-link")
            let detailLink = links.count > 1 ? links.element(boundBy: 1) : links.firstMatch
            if detailLink.waitForExistence(timeout: 3) {
                detailLink.tap()
                _ = wait(app.navigationBars.firstMatch, 6)
                let mark = app.buttons["标记已看"]
                let unmark = app.buttons["取消已看"]
                if mark.waitForExistence(timeout: 2) || unmark.waitForExistence(timeout: 1) {
                    shot(app, "03-detail-local")
                } else {
                    shot(app, "03-detail-local-unavailable")
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }

            app.navigationBars.buttons.element(boundBy: 0).tap()
        } else {
            shot(app, "04-list-detail-unavailable")
        }

        // 06 专题二级页（漫威专题：多子清单）
        for _ in 0..<8 { app.swipeDown() }
        let marvel = app.staticTexts["漫威专题"]
        if marvel.waitForExistence(timeout: 6) {
            marvel.tap()
            _ = wait(app.navigationBars["漫威专题"], 6)
            shot(app, "06-topic-detail")

            /* 06b 专题里的影片行（第七批第 4 步）：点第一个入口进清单，拍大行尺寸。
             * 入口卡带 topic-entry-N 标识，不按片名文字找。 */
            let firstEntry = app.descendants(matching: .any)["topic-entry-0"]
            if firstEntry.waitForExistence(timeout: 4) {
                firstEntry.tap()
                _ = wait(app.navigationBars.firstMatch, 6)
                settle(0.6)          // 推送转场没有可断言的完成信号，等它走完再拍，免得拍到中间帧
                shot(app, "06b-topic-list")
                /* 06c 简介展开态（第八批第 2 步）：第一行若有「展开」就点开再截一张。
                 * 找不到按钮（该条没有简介）就如实标 unavailable，不伪造。 */
                let toggle = app.buttons["intro-toggle"].firstMatch
                if toggle.waitForExistence(timeout: 4) {
                    toggle.tap()
                    shot(app, "06c-topic-intro-open")
                } else {
                    shot(app, "06c-topic-intro-unavailable")
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()

            /* 06d 另一个专题（星战，单子清单）：确认大行改动不只在漫威专题里成立。 */
            let sw = app.staticTexts["星球大战专题"]
            if sw.waitForExistence(timeout: 5) {
                sw.tap()
                _ = wait(app.navigationBars.firstMatch, 6)
                shot(app, "06d-topic-other")
                app.navigationBars.buttons.element(boundBy: 0).tap()
            }
        } else {
            shot(app, "06-topic-detail-unavailable")
        }

        // 07 我的片单（可能是空状态，如实截）
        app.tabBars.buttons["我的片单"].tap()
        _ = wait(app.navigationBars["我的片单"], 6)
        shot(app, "07-watchlist")

        // 08 我的
        app.tabBars.buttons["我的"].tap()
        _ = wait(app.navigationBars["我的"], 6)
        shot(app, "08-mine")

        // 09 点播（第六批第 2 步新增 tab）：seed 只写 example.test 假域名源，
        // 网络请求必然失败 → 截图如实显示加载/失败态，不伪造真实源。
        app.tabBars.buttons["点播"].tap()
        _ = wait(app.navigationBars["点播"], 6)
        shot(app, "09-vod")

        // 09b 点播 TVBox 渠道（双渠道任务）：切到 TVBox 再截一张，验证渠道分段与空/有源状态。
        let vodPicker = app.segmentedControls["vod-channel-picker"]
        if vodPicker.waitForExistence(timeout: 4), vodPicker.buttons["TVBox"].exists {
            vodPicker.buttons["TVBox"].tap()
            settle(0.8)
            shot(app, "09b-vod-tvbox")
            vodPicker.buttons["常规"].tap()
            settle(0.4)
        } else {
            shot(app, "09b-vod-tvbox-unavailable")
        }

        // 09c / 09d 点播源管理：常规 / TVBox 两个列表（我的 → 管理点播源）
        app.tabBars.buttons["我的"].tap()
        _ = wait(app.navigationBars["我的"], 6)
        let manage = app.staticTexts["管理点播源"]
        for _ in 0..<8 {
            if manage.exists { break }
            app.swipeUp()
        }
        if manage.exists {
            manage.tap()
            _ = wait(app.navigationBars["点播源"], 6)
            shot(app, "09c-vod-sources-regular")
            let srcPicker = app.segmentedControls["vod-sources-channel"]
            if srcPicker.waitForExistence(timeout: 4), srcPicker.buttons.count > 1 {
                srcPicker.buttons.element(boundBy: 1).tap()
                settle(0.6)
                shot(app, "09d-vod-sources-tvbox")
                srcPicker.buttons.element(boundBy: 0).tap()
            } else {
                shot(app, "09d-vod-sources-tvbox-unavailable")
            }
            app.navigationBars.buttons.element(boundBy: 0).tap()
        } else {
            shot(app, "09c-vod-sources-regular-unavailable")
        }

        // 02 首页搜索（蜘蛛侠）放在最后：键盘弹出后不再切 tab，避免 TabBar 被键盘挡住。
        app.tabBars.buttons["推荐"].tap()
        let field = app.textFields["home-search-field"]
        if field.waitForExistence(timeout: 8) {
            field.tap()
            field.typeText("蜘蛛侠")
            // 等「候选容器」或「失败重试」出现，不能拿热门池里的同名海报当候选
            let box = app.descendants(matching: .any)["search-suggestions"]
            let failed = app.descendants(matching: .any)["search-failed"]
            if wait(box, 15) {
                shot(app, "02-search")
                // 顺手点第一条候选进详情，补一张 03-detail（豆瓣详情，不是本地条目）
                let first = box.staticTexts.firstMatch
                if first.exists {
                    first.tap()
                    let addBtn = app.buttons.matching(NSPredicate(format: "label CONTAINS '我的片单'")).firstMatch
                    if wait(addBtn, 8) {
                        shot(app, "03-detail")
                    } else {
                        shot(app, "03-detail-unavailable")
                    }
                }
            } else if wait(failed, 3) {
                shot(app, "02-search-failed")
            } else {
                shot(app, "02-search-timeout")
            }
        } else {
            shot(app, "02-search-field-missing")
        }
    }

    /* iPad 适配验收（2026-12-19 任务书第 3 条 + 约束「CI 加 iPad 模拟器截图」）。
     * 只由 screenshots.yml 的 screenshots-ipad job 用 -only-testing 指定；
     * 与主 tour 同一口径：不 mock 网络，拉不到就截当前状态并如实命名（unavailable）。
     * 覆盖：首页（多列海报墙）、五个 tab 铺满、详情双栏、播放器控制条（-uitest-player）。 */
    func testIpadLayout() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad-only layout test")
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-seed"]
        app.launch()

        _ = wait(app.tabBars.firstMatch, 15)
        _ = wait(app.staticTexts["最近热门电影"], 15)
        shot(app, "ipad-01-home")

        tab(app, "我的片单") { shot(app, "ipad-02-watchlist") }
        tab(app, "专题") {
            _ = wait(app.navigationBars["专题"], 6)
            shot(app, "ipad-03-topics")
            /* 详情双栏：专题 → 清单 → 条目详情（与主 tour 同一条路，不新开入口）。 */
            let endgame = app.staticTexts["终局之战往后 · 追到《毁灭之日》"]
            for _ in 0..<6 {
                if endgame.exists { break }
                app.swipeUp()
            }
            if endgame.exists {
                endgame.tap()
                _ = wait(app.navigationBars.firstMatch, 6)
                let links = app.descendants(matching: .any).matching(identifier: "item-detail-link")
                let link = links.count > 1 ? links.element(boundBy: 1) : links.firstMatch
                if link.waitForExistence(timeout: 3) {
                    link.tap()
                    _ = wait(app.navigationBars.firstMatch, 6)
                    settle(0.6)
                    shot(app, "ipad-06-detail")
                    app.navigationBars.buttons.element(boundBy: 0).tap()
                } else {
                    shot(app, "ipad-06-detail-unavailable")
                }
                app.navigationBars.buttons.element(boundBy: 0).tap()
            } else {
                shot(app, "ipad-06-detail-unavailable")
            }
        }
        tab(app, "点播") {
            _ = wait(app.navigationBars["点播"], 6)
            shot(app, "ipad-04-vod")
        }
        tab(app, "我的") {
            _ = wait(app.navigationBars["我的"], 6)
            shot(app, "ipad-05-mine")
        }

        /* 播放器控制条：iPad 上没有可播的真实源，正常路径进不去 —— 用启动参数
         * `-uitest-player` 直接弹播放页拍控制层（地址 example.test，画面本来不出图）。 */
        app.terminate()
        app.launchArguments = ["-uitest-seed", "-uitest-player"]
        app.launch()
        let toggle = app.buttons["player-danmaku-toggle"]
        if toggle.waitForExistence(timeout: 12) {
            settle(0.8)
            shot(app, "ipad-07-player-controls")
            XCTAssertTrue(app.buttons["player-close"].exists)
            XCTAssertFalse(app.buttons["player-fullscreen-toggle"].exists, "iPad follows scene orientation")
        } else {
            shot(app, "ipad-07-player-controls-unavailable")
        }
    }

    // p25: verify app chrome is reachable without touching the native playback controls.
    func testPhonePlayerChrome() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest-seed", "-uitest-player"]
        app.launch()
        let close = app.buttons["player-close"]
        XCTAssertTrue(close.waitForExistence(timeout: 12), "App close must be reachable")
        XCTAssertTrue(app.buttons["player-fullscreen-toggle"].exists)
        XCTAssertTrue(app.buttons["player-danmaku-toggle"].exists)
        XCTAssertTrue(app.buttons["player-fill-toggle"].exists)
        shot(app, "phone-p25-player")
        if !close.isHittable { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
        XCTAssertTrue(close.isHittable)
        close.tap()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 10))
        app.tabBars.buttons["点播"].tap()
        XCTAssertTrue(app.tabBars.firstMatch.isHittable)
        shot(app, "phone-p25-vod-tab")
    }

    /// tab 切换：iPadOS 的 TabView 可能不以 tabBars 暴露，退回同名按钮；都点不到就截缺页。
    private func tab(_ app: XCUIApplication, _ name: String, _ body: () -> Void) {
        if app.tabBars.buttons[name].waitForExistence(timeout: 4) {
            app.tabBars.buttons[name].tap()
        } else if app.buttons[name].firstMatch.waitForExistence(timeout: 4) {
            app.buttons[name].firstMatch.tap()
        } else {
            shot(app, "ipad-tab-missing-" + name)
            return
        }
        settle(0.6)
        body()
    }

    // MARK: - 工具

    /// 条件等待：元素已存在直接返回，否则等 predicate，不用固定 sleep。
    private func wait(_ element: XCUIElement, _ timeout: TimeInterval) -> Bool {
        if element.exists { return true }
        let exp = expectation(for: NSPredicate(format: "exists == true"), evaluatedWith: element)
        return XCTWaiter().wait(for: [exp], timeout: timeout) == .completed
    }

    /// 等转场动画走完。系统没给「动画结束」这类可断言的信号，只能给一个短固定等待，
    /// 仅用于截图前（第八批第 2 步：06b 曾拍到推送中间帧）。不改任何界面行为。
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
