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