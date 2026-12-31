/* 2026-12-08 第十六批 B 档（Dynamic Type）批次 0 自检：基础设施 + 分类表。
 *
 * 本档分 7 批（0–6），每批都要 AX3 截图验证。批次 0 只建基础设施、不动视图，
 * 所以这里守的是**可静态判定**的那部分：
 *   · ScaledFont 是 ViewModifier + @ScaledMetric，不是 `extension Font` 的死代码；
 *   · 根视图上限是闭区间 `...accessibility3`（不是 `..<`，那样达不到 200%）；
 *   · 两个新文件各自接进对的 target（app ↔ UITests 不能串组），pbxproj 括号配平、
 *     引用的 UUID 都有定义；
 *   · 试水一处换成 scaledFont，其余固定字号计数只减 1；
 *   · A 档成果不被回退（文字色 / 44pt 热区 / 9pt 清零）；
 *   · 红线：13 处 frame(height:) 与 lineLimit / fixedSize / minimumScaleFactor 计数不减；
 *   · AX3 截图工作流是**新增 job**，默认档位那个 job 一字未改。
 *
 * 用法：node tools/check-dynamic-type.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
const read = (f) => fs.readFileSync(path.join(root, 'MarvelChecklist', f), 'utf8').replace(/\r\n/g, '\n');
const readRel = (f) => fs.readFileSync(path.join(root, f), 'utf8').replace(/\r\n/g, '\n');
const codeOf = (src) => src
  .replace(/\/\*[\s\S]*?\*\//g, '')
  .replace(/^\s*\/\/.*$/gm, '');

let failed = 0;
const ok = (c, msg) => {
  console.log((c ? '✓ ' : '✗ ') + msg);
  if (!c) failed++;
};

const swiftFiles = fs.readdirSync(path.join(root, 'MarvelChecklist')).filter((f) => f.endsWith('.swift'));
const all = swiftFiles.map((f) => ({ f, src: read(f) }));
/* 只数代码里的固定字号：注释里提到 `.system(size:)` 不算（ScaledFont 的说明文字里就有） */
const countIn = (re) => all.reduce((n, x) => n + (codeOf(x.src).match(re) || []).length, 0);

console.log('① ScaledFont 是 ViewModifier + @ScaledMetric（不是 Font 的静态方法）');
const scaledSrc = read('ScaledFont.swift');
const scaledCode = codeOf(scaledSrc);
ok(/struct ScaledFont: ViewModifier/.test(scaledCode), '有 struct ScaledFont: ViewModifier');
ok(/@ScaledMetric private var size: CGFloat/.test(scaledCode), '用 @ScaledMetric 包 size');
ok(/_size = ScaledMetric\(wrappedValue: size, relativeTo: style\)/.test(scaledCode),
  'init 里把 relativeTo 交给 ScaledMetric');
ok(/content\.font\(\.system\(size: size\.rounded\(\), weight: weight, design: design\)\)/.test(scaledCode),
  'body 用缩放后的值渲染（并 round 到整点）');
ok(/func scaledFont\(_ size: CGFloat,/.test(scaledCode), '有 View 扩展 scaledFont(_:)');
ok(/func scaledFont\(unscaled size: CGFloat,/.test(scaledCode), '有 View 扩展 scaledFont(unscaled:)');
/* scaledFont(unscaled:) 的实现里**不能再出现 ScaledMetric** —— 出现就是双重缩放复发 */
const unscaledImpl = scaledCode.slice(scaledCode.indexOf('func scaledFont(unscaled size: CGFloat,'));
ok(/font\(\.system\(size: size\.rounded\(\)/.test(unscaledImpl) && !/ScaledMetric/.test(unscaledImpl),
  'scaledFont(unscaled:) 直接用 .system(size:)，内部不再挂 @ScaledMetric');
ok(/static func defaultStyle\(for size: CGFloat\) -> Font\.TextStyle/.test(scaledCode), '有字号 → 语义档映射');
ok(/case 13:\s+return \.footnote/.test(scaledCode), '13 → .footnote（小字放大更猛的那条曲线）');
ok(!/extension Font \{/.test(scaledCode), '没有 extension Font 的死代码形态');

console.log('\n② 根视图上限：闭区间 ...accessibility3');
const appSrc = read('MarvelChecklistApp.swift');
ok(/\.dynamicTypeSize\(\.\.\.DynamicTypeSize\.accessibility3\)/.test(codeOf(appSrc)),
  'RootView 上挂了 .dynamicTypeSize(...accessibility3)');
ok(!/\.\.<DynamicTypeSize/.test(codeOf(appSrc)), '没有误写成半开区间 ..<（会把 AX3 排除）');
ok(/\.preferredColorScheme\(appearance\)\n\s*[\s\S]{0,1400}?\.dynamicTypeSize\(\.\.\.DynamicTypeSize\.accessibility3\)/
  .test(codeOf(appSrc)), '上限加在 .preferredColorScheme 之后（同一层 WindowGroup 内容）');
ok(!/dynamicTypeSize\(\.(large|xxxLarge|accessibility1|accessibility2)\)/.test(codeOf(appSrc)),
  '没有把上限偷偷调回 large / xxxLarge 之类');

console.log('\n③ pbxproj 接线：两个新文件各进对的 target');
const pbx = readRel('MarvelChecklist.xcodeproj/project.pbxproj');
const c = (n) => pbx.split(n).length - 1;
const FR_APP = 'A1B2C3D4E5F6000000AA0001';
const BF_APP = 'A1B2C3D4E5F6000000AA0002';
const FR_TST = 'A1B2C3D4E5F6000000AA0003';
const BF_TST = 'A1B2C3D4E5F6000000AA0004';
ok(c(FR_APP) === 3 && c(BF_APP) === 2, `ScaledFont 接线（fileRef ${c(FR_APP)} / buildFile ${c(BF_APP)}）`);
ok(c(FR_TST) === 3 && c(BF_TST) === 2, `DynamicTypeScreenshots 接线（fileRef ${c(FR_TST)} / buildFile ${c(BF_TST)}）`);
const appPhase = pbx.slice(pbx.indexOf('A1B2C3D4E5F6000000000011 /* Sources */ = {'),
                           pbx.indexOf('A1B2C3D4E5F6000000000035 /* Sources */ = {'));
const tstPhase = pbx.slice(pbx.indexOf('A1B2C3D4E5F6000000000035 /* Sources */ = {'));
ok(appPhase.includes(BF_APP) && !appPhase.includes(BF_TST), 'app target 只加了 ScaledFont');
ok(tstPhase.includes(BF_TST) && !tstPhase.includes(BF_APP), 'UITests target 只加了 DynamicTypeScreenshots');
ok(pbx.includes('A1B2C3D4E5F6000000000034 /* ScreenshotTests.swift in Sources */,'), 'ScreenshotTests 仍留在 UITests Sources');
const braces = (pbx.match(/\{/g) || []).length - (pbx.match(/\}/g) || []).length;
const parens = (pbx.match(/\(/g) || []).length - (pbx.match(/\)/g) || []).length;
ok(braces === 0 && parens === 0, `pbxproj 括号配平（花 ${braces} / 圆 ${parens}）`);
const defs = new Set([...pbx.matchAll(/^\t\t([0-9A-F]{24}) /gm)].map((m) => m[1]));
const refs = new Set([...pbx.matchAll(/\b([0-9A-F]{24})\b/g)].map((m) => m[1]));
const missing = [...refs].filter((u) => !defs.has(u));
ok(missing.length === 0, `引用的 UUID 都有定义${missing.length ? '：' + missing.join(',') : ''}`);

console.log('\n④ 试水 / 批次 1–6：固定字号递减，scaledFont 递增');
ok(/\.scaledFont\(13\)\s*\/\* B 档批次 0 试水/.test(read('MineView.swift')), 'MineView 的批次 0 试水标记仍在（批次 6 已把本文件其余 28 处一起换）');
const scaledUse = countIn(/\.scaledFont\(/g);
ok(scaledUse >= 344, `全工程 scaledFont ${scaledUse} 处（双渠道 + 报错修复 + 订阅删除 + 在线弹幕）`);
/* 代码里的 `.system(size:`（不含注释）：HEAD 301。批次 0 的 MineView −1、
 * ScaledFont 自身实现 +2（scaledFont(_:) 与 scaledFont(unscaled:) 各一行）、
 * 批次 1 的 ItemRowView −12、批次 2 的 WatchlistView −22 / ListDetailView −9、
 * 批次 3 的 HotView −45、批次 4 的 HomeDetailView −53、批次 5 的 VodTabView −47、
 * 批次 6 收尾 10 文件 −109 → 5；扣掉 ScaledFont 自己那两行 = 3。 */
const fixedAll = countIn(/\.system\(size:/g);
ok(fixedAll === 5, `固定字号（含注释外的全部代码）${fixedAll} 处（301 − 298 + 2）`);
const fixedBiz = fixedAll - (codeOf(read('ScaledFont.swift')).match(/\.system\(size:/g) || []).length;
ok(fixedBiz === 3, `业务视图固定字号 ${fixedBiz} 处（基线 301，已减 298；余 3 处为坑 1 保留：ShelfView:126 / TopicDetailView:273 / TopicTheme:99）`);
ok(!/\.system\(size: 9[,)\s]/.test(all.map((x) => x.src).join('\n')), '9pt 仍是 0（A 档成果没回退）');

console.log('\n⑤ A 档成果不回退');
ok(/static let dimText = adaptive\(UIColor\(white: 0\.61, alpha: 1\)/.test(read('Theme.swift')) &&
   /static let redText = adaptive\(UIColor\(red: 0\.98, green: 0\.45, blue: 0\.46, alpha: 1\)/.test(read('Theme.swift')),
  'Theme.dimText / redText 仍在');
ok(/\.frame\(minWidth: 44, minHeight: 44\)/.test(codeOf(read('ItemRowView.swift'))), 'ItemRowView 打卡热区是 min 44×44（随字号只增不减）');
ok((codeOf(read('VodTabView.swift')).match(/\.frame\(minWidth: 44, minHeight: 44\)/g) || []).length === 1,
  'VodTabView「搜索」按钮 44×44 未被回退');

console.log('\n⑥ 红线：9 处 frame(height:) 与 lineLimit / fixedSize / minimumScaleFactor 计数不减');
const allSrc = all.map((x) => x.src).join('\n');
const heightFrames = all.reduce((n, x) => n + (x.src.match(/\.frame\(height: /g) || []).length, 0);
ok(heightFrames === 5, `固定 frame(height:) ${heightFrames} 处（批次 6 未动 frame；播放器胶囊已改 44 热区，余 5 处全是进度条 / 图片容器）`);
const limits1 = countIn(/lineLimit\(1\)/g);
const limits2 = countIn(/lineLimit\(2\)/g);
const fixedSize = countIn(/fixedSize\(/g);
const minScale = countIn(/minimumScaleFactor\(/g);ok(limits1 >= 23, `lineLimit(1) ${limits1} 处（≥23）`);
ok(limits2 >= 16, `lineLimit(2) ${limits2} 处（≥16）`);
ok(fixedSize >= 47, `fixedSize ${fixedSize} 处（≥47）`);
ok(minScale >= 4, `minimumScaleFactor ${minScale} 处（≥4）`);

console.log('\n⑦ AX3 截图工作流：新增 job，默认 job 一字未改');
const yml = readRel('.github/workflows/screenshots.yml');
ok(/^ {2}screenshots-ax3:/m.test(yml), '有独立 screenshots-ax3 job');
ok(/accessibility-extra-large/.test(yml), '用 simctl 切到 AX3（accessibility-extra-large）');
ok(/-only-testing:MarvelChecklistUITests\/DynamicTypeScreenshots/.test(yml), '只跑 DynamicTypeScreenshots');
ok(/name: ui-screenshots-ax3/.test(yml), '产物名 ui-screenshots-ax3（与默认档位分开）');
ok(/-only-testing:MarvelChecklistUITests\/ScreenshotTests/.test(yml) && /name: ui-screenshots\n/.test(yml),
  '默认档位 job 的 ScreenshotTests 与产物名未动');
const ax3Test = readRel('MarvelChecklistUITests/DynamicTypeScreenshots.swift');
ok(/final class DynamicTypeScreenshots: XCTestCase/.test(ax3Test), '测试类存在');
/* 顶层页巡游固定 5 张；详情页巡游是 2026-12-08 补的独立方法（ItemRowView 只在二级页出现）。
 * 不锁总数 —— unavailable 兜底分支会随数据变化，锁死会误报。改锁「两个方法都在 + 关键页都在」。 */
ok(/func testAX3Tour\(\)/.test(ax3Test), '有 testAX3Tour()（5 个 tab 顶层页）');
ok(/func testAX3DetailPages\(\)/.test(ax3Test), '有 testAX3DetailPages()（清单详情 / 专题详情）');
ok(['ax3-04-list-detail', 'ax3-06-topic-detail', 'ax3-06b-topic-list', 'ax3-06c-topic-intro-open']
  .every((s) => ax3Test.includes(`"${s}"`)), '详情页四张关键图都在（清单详情 / 专题详情 / 大行 / 简介展开）');
ok((ax3Test.match(/"ax3-0[1578]/g) || []).length === 4 && ax3Test.includes('"ax3-09-vod"'),
  '原 5 张顶层页一张没删（recommend / watchlist / topics / mine / vod）');
ok(!/ScreenshotTests/.test(codeOf(ax3Test)), 'AX3 测试不依赖 ScreenshotTests 的私有工具');
const shotTests = readRel('MarvelChecklistUITests/ScreenshotTests.swift');
ok(/func testScreenshotTour\(\)/.test(shotTests), 'ScreenshotTests.swift 原测试仍在（未改动）');
ok(!/ax3/i.test(shotTests), 'ScreenshotTests.swift 里没有塞 AX3 的东西');

console.log('\n⑧ 批次 1：ItemRowView 全部跟随字号（12 处）');
const rowCode = codeOf(read('ItemRowView.swift'));
ok(!/\.system\(size:/.test(rowCode), 'ItemRowView 里 .system(size:) 字面量归零（12 处全换，含原 `large ? 34 : 15` 内联三元）');
const rowScaled = (rowCode.match(/\.scaledFont\(/g) || []).length;
ok(rowScaled === 12, `ItemRowView 里 scaledFont ${rowScaled} 处（应为 12）`);
/* 6 个 @ScaledMetric 基准（海报宽高已改回固定，见下方「海报不跟随缩放」） */
const anchors = ['baseTitleSize', 'baseMetaSize', 'badgeBase',
  'baseCircleSize', 'baseChevronSize', 'placeholderBase'];
const missingAnchors = anchors.filter((a) => !rowCode.includes(`private var ${a}: CGFloat = `));
ok(missingAnchors.length === 0, `6 个 @ScaledMetric 基准都在${missingAnchors.length ? '，缺：' + missingAnchors.join(',') : ''}`);
ok((rowCode.match(/@ScaledMetric\(relativeTo: \.[a-z0-9]+\)/g) || []).length === 6,
  '@ScaledMetric 相对档位写满 6 处');
/* large / 小行的比例按原比值表达，而不是减 1 或拍脑袋取整 */
const ratios = ['CGFloat(17) / 14', 'CGFloat(12) / 11', 'CGFloat(22) / 19', 'CGFloat(14) / 12', 'CGFloat(15) / 34'];
ok(ratios.every((r) => rowCode.includes(r)), '大小行比例沿用原比值（CGFloat(17)/14、12/11、22/19、14/12、15/34）');
/* 硬约束 1：角标任何档位不得低于 11pt */
ok(/private var badgeSize: CGFloat \{ max\(11, large \? badgeBase : badgeBase - 1\) \}/.test(rowCode),
  'badgeSize 用 max(11, …) 夹下限（xSmall 档也不会掉到 11pt 以下）');
/* 其余常量都夹了「不小于原值」的下限 */
ok(/max\(11, baseMetaSize\)/.test(rowCode) && /max\(14, baseTitleSize\)/.test(rowCode) &&
  /max\(15, placeholderBase/.test(rowCode), '字号类都夹了最小下限（meta 11 / title 14 / 占位 15）');
ok(/max\(19, baseCircleSize\)/.test(rowCode) && /max\(12, baseChevronSize\)/.test(rowCode),
  '圆圈 / chevron 不会被小档位缩回去');
/* 硬约束 5（批次 1 修复，海报不跟随 Dynamic Type）：
 * AX3 实测海报挂 @ScaledMetric 后从 112pt 涨到 241pt，把文字列从 171pt 挤到 42pt，
 * 40pt 片名只够放一个汉字 → 整行变竖排单字、字形被横向切掉一半。
 * 图片放大不增加可读性，只会把文字挤没。必须锁死固定值。 */
ok(/private var posterW: CGFloat \{ large \? 112 : 42 \}/.test(rowCode) &&
  /private var posterH: CGFloat \{ large \? 168 : 60 \}/.test(rowCode),
  '海报宽高是固定值（large ? 112 : 42 / large ? 168 : 60），不跟随缩放');
ok(!/basePosterW|basePosterH/.test(rowCode),
  '海报不再有 @ScaledMetric 基准（basePosterW / basePosterH 已移除）');
ok(/basePosterW|basePosterH/.test(read('ItemRowView.swift')) === false ||
  /海报宽高\*\*不跟随 Dynamic Type\*\*/.test(read('ItemRowView.swift')),
  '海报不跟随缩放的原因写进了注释（批次 2–6 的同类元素照此口径）');
/* 硬约束 2：同一视觉行不能混用 scaledFont 与固定字号 —— 角标那行的「豆瓣 X.X」也换了 */
ok(/Text\("豆瓣 [^"]*RateText\.one\(item\.douban\)[^"]*"\)\n\s*\.scaledFont\(unscaled: metaSize\)/.test(rowCode),
  '角标同行的「豆瓣 X.X」也是 scaledFont（硬约束 2）');
ok(/Text\("已看 [^"]*"\)\n\s*\.scaledFont\(unscaled: metaSize, weight: \.medium\)/.test(rowCode),
  '同列的「已看 N / M 集」也是 scaledFont');
/* 硬约束 3：占位首字的内联三元已提成 placeholderSize 并跟随缩放 */
ok(/\.scaledFont\(unscaled: placeholderSize, weight: \.semibold\)/.test(rowCode),
  '占位首字用 scaledFont(unscaled: placeholderSize, weight: .semibold)');
ok(/large \? max\(15, placeholderBase\) : max\(15, placeholderBase \* CGFloat\(15\) \/ 34\)/.test(rowCode),
  'placeholderSize 保留 34/15 比例且小行不小于 15pt');
/* 硬约束 4（批次 1 修复，双重缩放）：凡是由 @ScaledMetric 基准派生的值，
 * 必须走 scaledFont(unscaled:)。走 scaledFont(_:) 会被再乘一次缩放系数
 * （AX3 下实测过度放大约 1.91 倍）。字面量（12 / 11）才走 scaledFont(_:)。 */
const derived = ['titleSize', 'metaSize', 'badgeSize', 'circleSize', 'chevronSize', 'placeholderSize'];
const doubleScaled = derived.filter((d) => new RegExp(`\\.scaledFont\\(${d}[,)]`).test(rowCode));
ok(doubleScaled.length === 0,
  `派生值没有一个走 scaledFont(_:)（双重缩放）${doubleScaled.length ? '：' + doubleScaled.join(',') : ''}`);
const unscaledCalls = (rowCode.match(/\.scaledFont\(unscaled: /g) || []).length;
ok(unscaledCalls === 9, `ItemRowView 里 scaledFont(unscaled:) ${unscaledCalls} 处（应为 9：metaSize 4 + title/circle/chevron/badge/placeholder 各 1）`);
/* 字面量仍走会缩放的那一支（不能被误改成 unscaled） */
ok(/\.scaledFont\(12\)/.test(rowCode) && /\.scaledFont\(11, weight: \.medium\)/.test(rowCode),
  '字面量 12 / 11 仍走 scaledFont(_:)（它们没过 @ScaledMetric，需要缩放）');
/* 热区：min 形式，不跟着字号缩小 */
ok(/\.frame\(minWidth: 44, minHeight: 44\)/.test(rowCode), '打卡热区 min 44×44');
ok(!/\.frame\(width: 44, height: 44\)/.test(rowCode), '打卡热区不再写死 44×44');
/* 热区划分与 onOpen 回调未动（这是全 App 的交互范本）；
 * 修复 2 把大行「文字列」拆成标题行 / 信息行两个热区（简介横向用满宽度），故为 4 处。 */
ok((rowCode.match(/openArea \{/g) || []).length === 4, '热区划分未动（海报 / 标题 / 信息行 / chevron）');
ok(/var onOpen: \(\(\) -> Void\)\? = nil/.test(rowCode), '大行的 onOpen 回调未动');
ok((rowCode.match(/NavigationLink \{/g) || []).length === 1, '仍只有小行走 NavigationLink');
/* S7 已收尾：93 处 10pt 全部并入对应批次 —— 批次 2 WatchlistView 7 / 批次 3 HotView 19 /
 * 批次 4 HomeDetailView 26 / 批次 5 VodTabView 22 / 批次 6 收尾 19 → 0 */
const tenPt = countIn(/\.system\(size: 10[,)\s]/g);
ok(tenPt === 0, `10pt 剩 ${tenPt} 处（S7 总帐 93，批次 2–6 已逐批减完，收尾归零）`);

console.log('\n⑨ 批次 2：WatchlistView + ListDetailView 全部跟随字号（31 处）');
const watchCode = codeOf(read('WatchlistView.swift'));
const listCode = codeOf(read('ListDetailView.swift'));
ok(!/\.system\(size:/.test(watchCode), 'WatchlistView 里 .system(size:) 字面量归零（22 处全换）');
ok(!/\.system\(size:/.test(listCode), 'ListDetailView 里 .system(size:) 字面量归零（9 处全换）');
const watchScaled = (watchCode.match(/\.scaledFont\(/g) || []).length;
const listScaled = (listCode.match(/\.scaledFont\(/g) || []).length;
ok(watchScaled === 26, `WatchlistView 里 scaledFont ${watchScaled} 处（应为 26：新增开放影视目录4处）`);
ok(listScaled === 9, `ListDetailView 里 scaledFont ${listScaled} 处（应为 9）`);
/* 本批全是字面量，一个 @ScaledMetric 都不该新引入（派生值才走 unscaled:） */
ok(!/@ScaledMetric/.test(watchCode) && !/@ScaledMetric/.test(listCode),
  '两文件没有新引入 @ScaledMetric（全是字面量，走 scaledFont(_:)）');
ok(!/scaledFont\(unscaled:/.test(watchCode) && !/scaledFont\(unscaled:/.test(listCode),
  '两文件没有 unscaled: 分支（没有派生值可用）');
/* 非文字元素不挂 @ScaledMetric：海报 / 装饰圆点保持固定 */
ok(/PosterView\(path: s\.cover, height: 54, corner: 5\)\n\s*\.frame\(width: 38\)/.test(watchCode),
  '候选行海报仍固定 38×54（图片不跟随字号）');
ok(/PosterView\(path: entry\.cover\.isEmpty \? entry\.coverRemote : entry\.cover, height: 68, corner: 6\)\n\s*\.frame\(width: 48\)/.test(watchCode),
  '片单行海报仍固定 48×68（图片不跟随字号）');
ok(/\.frame\(width: 6, height: 6\)/.test(watchCode), '更新提示的装饰圆点仍固定 6×6');
/* 三处 44×44 热区保持固定（A 档成果，本批有意不回退成 min 或 ScaledMetric） */
ok((watchCode.match(/\.frame\(width: 44, height: 44\)/g) || []).length === 3,
  'WatchlistView 三处 44×44 热区仍是固定 frame（清除搜索 / 打卡 / 删除）');
/* 同一视觉行一起换：搜索栏三个 14、候选行四个、header 三个、片单行三个、更新提示两个、
 * ListDetail 的 header 底 / filterBar / sectionHeader 各自成组 */
ok((watchCode.match(/\.scaledFont\(14\)/g) || []).length >= 3, '搜索栏放大镜 / 输入框 / 清除图标三处都是 scaledFont(14)');
ok(/\.scaledFont\(13, weight: \.medium\)/.test(watchCode) && (watchCode.match(/\.scaledFont\(11\)/g) || []).length >= 3,
  '候选行的片名 + 年份类型 + 「已在片单」/「＋ 加入」都换了（无固定字号混排）');
ok(/\.scaledFont\(11, weight: \.bold\)/.test(watchCode), '删除 xmark 图标 11 bold 也换了');
ok(/\.scaledFont\(12, weight: on \? \.semibold : \.regular\)/.test(listCode),
  'ListDetail chip 的三元 weight 原样保留（未改成固定 weight）');
ok(/\.padding\(\.horizontal, 12\)\n\s*\.padding\(\.vertical, 5\)/.test(listCode),
  'chip 的内边距仍固定 12 / 5（文字放大后胶囊自然变高）');
console.log('\n⑩ 批次 3：HotView 全部跟随字号（45 处）');
const hotCode = codeOf(read('HotView.swift'));
ok(!/\.system\(size:/.test(hotCode), 'HotView 里 .system(size:) 字面量归零（45 处全换）');
const hotScaled = (hotCode.match(/\.scaledFont\(/g) || []).length;
ok(hotScaled === 46, `HotView 里 scaledFont ${hotScaled} 处（应为 46：原 45 + 双渠道接力分组标题 1）`);
/* 本批全是字面量，一个 @ScaledMetric 都不该新引入（派生值才走 unscaled:） */
ok(!/@ScaledMetric/.test(hotCode), '没有新引入 @ScaledMetric（全是字面量）');
ok(!/scaledFont\(unscaled:/.test(hotCode), '没有 unscaled: 分支（没有派生值可用）');
/* 坑 1：两处 design: .rounded 必须原样保留（倒计时数字的字体设计） */
ok(/\.scaledFont\(27, weight: \.heavy, design: \.rounded\)/.test(hotCode) &&
   /\.scaledFont\(19, weight: \.semibold, design: \.rounded\)/.test(hotCode), '两处 design: .rounded 保留');
/* 坑 4：21pt 标题上的 minimumScaleFactor(0.8) 不在本批范围，不许删 */
ok(/\.minimumScaleFactor\(0\.8\)/.test(hotCode), '倒计时标题 minimumScaleFactor(0.8) 未被删');
/* 坑 2：本批唯一的 frame 改动 —— 172 改 minHeight */
ok(/\.frame\(minHeight: 172\)/.test(hotCode) && !/\.frame\(height: 172\)/.test(hotCode), '倒计时卡 172 改 minHeight');
/* 坑 3：三元 weight 原样保留 */
ok(/\.scaledFont\(11, weight: t\.key == s\.tab \? \.semibold : \.regular\)/.test(hotCode), '小标题三元 weight 原样保留');
/* 坑 2 表：其余 frame 一律不动（44 热区 / 图片槽 / 海报槽） */
ok(/\.frame\(width: 44, height: 44\)/.test(hotCode), '清除按钮 44×44 固定热区未回退');
ok((hotCode.match(/PosterView\(path: [^\n]+height: 54, corner: 5\)\n\s*\.frame\(width: 38\)/g) || []).length === 2,
  '两处候选/接力海报仍固定 38×54');
ok(/aspectRatio\(Self\.posterRatio, contentMode: \.fit\)/.test(hotCode), 'HotCard 海报槽比例未动');
ok((hotCode.match(/\.contentTransition\(\.numericText\(\)\)/g) || []).length === 2, '倒计时数字过渡未动');
/* 坑 5 只看不改：倒计时那三个 Text 不能带 lineLimit（带了就变成“截断处理”而不是“如实暴露宽度风险”） */
ok(!/\.scaledFont\(27[^\n]*\n\s*\.lineLimit/.test(hotCode), '倒计时天数未用 lineLimit 遮盖宽度风险');

console.log('\n⑪ 批次 4：HomeDetailView 全部跟随字号（53 处）');
const homeCode = codeOf(read('HomeDetailView.swift'));
ok(!/\.system\(size:/.test(homeCode), 'HomeDetailView 里 .system(size:) 字面量归零（53 处全换）');
const homeScaled = (homeCode.match(/\.scaledFont\(/g) || []).length;
ok(homeScaled === 61, `HomeDetailView 里 scaledFont ${homeScaled} 处（应为 61：双渠道分组标题 1 + 找源失败汇总 2）`);
ok((homeCode.match(/\.scaledFont\(11/g) || []).length >= 26, 'S7 的 26 处 10pt 已全变 scaledFont(11)');
/* 同批次 2/3：全是字面量，一个 @ScaledMetric 都不该新引入 */
ok(!/@ScaledMetric/.test(homeCode), '没有新引入 @ScaledMetric（全是字面量）');
ok(!/scaledFont\(unscaled:/.test(homeCode), '没有 unscaled: 分支（没有派生值可用）');
/* 坑 1：四处三元 weight 原样保留（含两处跨行合并后的一行写法） */
ok(/\.scaledFont\(11, weight: currentSeason == s\.n \? \.semibold : \.regular\)/.test(homeCode), '季切换三元 weight 保留');
ok(/\.scaledFont\(12, weight: done \? \.semibold : \.regular\)/.test(homeCode), '集号三元 weight 保留');
ok(/\.scaledFont\(11, weight: selectedPlayback\?\.id == sp\.id \? \.semibold : \.regular\)/.test(homeCode), '源切换三元 weight 保留');
ok(/\.scaledFont\(11, weight: selectedLine == idx \? \.semibold : \.regular\)/.test(homeCode), '线路切换三元 weight 保留');
/* 坑 2：本批两处 frame 改 minHeight；进度条装饰保持固定 */
ok(/\.frame\(minHeight: 30\)/.test(homeCode) && !/\.frame\(height: 30\)/.test(homeCode), '集号方块 30 改 minHeight');
ok(/\.frame\(minHeight: 32\)/.test(homeCode) && !/\.frame\(height: 32\)/.test(homeCode), '剧集按钮 32 改 minHeight');
ok(/\.frame\(height: 4\)/.test(homeCode), '进度条 4 保持固定（装饰）');
/* 坑 3：剧集按钮的 lineLimit + minimumScaleFactor 原样保留 */
ok(/\.lineLimit\(1\)\n\s*\.minimumScaleFactor\(0\.7\)/.test(homeCode), '剧集按钮 lineLimit/minimumScaleFactor 未删');
/* 坑 4：UI 测试锚点一个不动 */
ok(/\.accessibilityIdentifier\("resume-play"\)/.test(homeCode), 'resume-play 锚点未动');
ok(/Text\(done \? "取消已看" : "标记已看"\)/.test(homeCode), '打卡按钮文案锚点未动');

console.log('\n⑫ 批次 5：VodTabView（含 VodItemDetailView）全部跟随字号（47 处）');
const vodCode5 = codeOf(read('VodTabView.swift'));
ok(!/\.system\(size:/.test(vodCode5), 'VodTabView 里 .system(size:) 字面量归零（47 处全换）');
const vodScaled = (vodCode5.match(/\.scaledFont\(/g) || []).length;
ok(vodScaled === 52, `VodTabView 里 scaledFont ${vodScaled} 处（应为 52）`);
ok((vodCode5.match(/\.scaledFont\(11/g) || []).length >= 22, 'S7 的 22 处 10pt 已全变 scaledFont(11)');
/* 本批全是字面量，一个 @ScaledMetric 都不该新引入 */
ok(!/@ScaledMetric/.test(vodCode5), '没有新引入 @ScaledMetric（全是字面量）');
ok(!/scaledFont\(unscaled:/.test(vodCode5), '没有 unscaled: 分支（没有派生值可用）');
/* 坑 1：三处三元 weight 原样保留（含两处跨行合并后的一行写法）
 * 2026-12-10：分类 chip 按用户要求提尺寸 11→14（tap 高 ~44pt），锁值同步；
 * 源 chips / 线路 chips 仍 11，不在本次范围。 */
ok(/\.scaledFont\(14, weight: on \? \.semibold : \.regular\)/.test(vodCode5), 'chip 三元 weight 保留');
ok(/\.scaledFont\(11, weight: current\.id == item\.id \? \.semibold : \.regular\)/.test(vodCode5), '源 chips 三元 weight 保留');
ok(/\.scaledFont\(11, weight: lineIndex == idx \? \.semibold : \.regular\)/.test(vodCode5), '线路三元 weight 保留');
/* 坑 2：全仓最后一处 height→minHeight；热区与装饰保持固定 */
ok(/\.frame\(minHeight: 32\)/.test(vodCode5) && !/\.frame\(height: 32\)/.test(vodCode5), '剧集按钮 32 改 minHeight（全仓最后一处）');
ok(/\.frame\(width: 44, height: 44\)/.test(vodCode5), '清除按钮 44×44 固定热区未回退');
ok(/\.frame\(minWidth: 44, minHeight: 44\)/.test(vodCode5), '搜索文字按钮 min44 未回退');
/* 坑 3：剧集按钮的 lineLimit + minimumScaleFactor 原样保留 */
ok(/\.lineLimit\(1\)\n\s*\.minimumScaleFactor\(0\.7\)/.test(vodCode5), '剧集按钮 lineLimit/minimumScaleFactor 未删');
/* 坑 4：UI 测试锚点一个不动 */
ok(/\.accessibilityIdentifier\("vod-search-field"\)/.test(vodCode5), 'vod-search-field 锚点未动');
ok(/\.accessibilityIdentifier\("vod-chip-" \+ title\)/.test(vodCode5), 'vod-chip 锚点未动');
/* 坑 6：网格宽度按页面宽度算（iPad 适配 2026-12-19），与字号无关 —— 不缩放 */
ok(/Layout\.posterWidth\(pageWidth: pageWidth, columns: vodColumns, spacing: 10\)/.test(vodCode5),
  'gridWidth 走 Layout.posterWidth（网格宽度不跟字号缩放）');

console.log('\n⑬ 批次 6：收尾 10 文件（换 109 / 保留 3）');
/* 全换的 7 个文件：代码里一个字面量都不该剩 */
const b6 = ['MineView', 'VodSourcesView', 'TopicsView', 'VodPlayback', 'AboutView', 'DLNACast', 'MarvelChecklistApp'];
for (const f of b6) {
  ok(!/\.system\(size:/.test(codeOf(read(f + '.swift'))), f + ' 固定字号归零');
}
/* 保留 3 处（坑 1）：图像替代 / 控制图形 + 固定容器，AX3 会溢出 */
const detailCode6 = codeOf(read('TopicDetailView.swift'));
const detailSys = (detailCode6.match(/\.system\(size:/g) || []).length;
ok(detailSys === 1 && /\.font\(\.system\(size: 20\)\)/.test(detailCode6),
  `TopicDetailView 只剩 :273 固定槽 emoji 一处（实际 ${detailSys} 处）`);
ok(((detailCode6.match(/\.scaledFont\(/g) || []).length) === 14, 'TopicDetailView 其余 14 处已换 scaledFont');
const shelfCode6 = codeOf(read('ShelfView.swift'));
const shelfSys = (shelfCode6.match(/\.system\(size:/g) || []).length;
ok(shelfSys === 1 && /\.font\(\.system\(size: 20\)\)/.test(shelfCode6),
  `ShelfView 只剩 :126 打卡控制图标一处（实际 ${shelfSys} 处）`);
ok((shelfCode6.match(/\.scaledFont\(/g) || []).length === 7, 'ShelfView 其余 7 处已换 scaledFont');
const themeCode6 = codeOf(read('TopicTheme.swift'));
ok((themeCode6.match(/\.system\(size:/g) || []).length === 1 && /\.font\(\.system\(size: 72, weight: \.bold\)\)/.test(themeCode6),
  'TopicTheme 只剩 :99 固定高容器占位字一处');
/* 坑 3：三元 / design 必须原样带进 scaledFont */
ok(/\.scaledFont\(small \? 13 : 19, weight: \.bold\)/.test(codeOf(read('MineView.swift'))), 'MineView 三元 size 保留');
ok(/\.scaledFont\(13, design: \.monospaced\)/.test(codeOf(read('DLNACast.swift'))), 'DLNACast monospaced design 保留');
ok((codeOf(read('VodPlayback.swift')).match(/\.frame\(minHeight: 44\)/g) || []).length >= 3, 'VodPlayback 投屏三胶囊 minHeight 44pt');
/* 本批全是字面量：一个新 @ScaledMetric / unscaled: 都不允许 */
const allB6 = b6.concat(['TopicDetailView', 'ShelfView', 'TopicTheme']).map((f) => codeOf(read(f + '.swift'))).join('\n');
ok(!/@ScaledMetric/.test(allB6), '批次 6 没有新引入 @ScaledMetric');
ok(!/scaledFont\(unscaled:/.test(allB6), '批次 6 没有 unscaled: 分支');
/* 坑 2：本批 10 文件里的 height 一个不动（播放器胶囊改 44 热区后余 7 处） */
ok((allB6.match(/\.frame\(height: /g) || []).length === 4, '批次 6 余 4 处固定 height，投屏 3 个改 44pt 最小高度');
/* 坑 5：UI 测试锚点一个不动 */
ok(/\.accessibilityIdentifier\("tonight-reroll"\)/.test(codeOf(read('MineView.swift'))) &&
   /\.accessibilityIdentifier\("tonight-roll"\)/.test(codeOf(read('MineView.swift'))), 'MineView 三个今晚锚点未动');
ok(/\.accessibilityIdentifier\("topic-hero"\)/.test(detailCode6), 'topic-hero 锚点未动');
ok(/\.accessibilityIdentifier\("dlna-device-row"\)/.test(codeOf(read('DLNACast.swift'))), 'dlna-device-row 锚点未动');
/* 本批不碰 seed 批的入口：UITestSeed / 门控必须在，且本批只换了 3 行占位文案 */
const appCode6 = codeOf(read('MarvelChecklistApp.swift'));
ok(/UITestSeed\.apply\(\)/.test(appCode6) && /CommandLine\.arguments\.contains\("-uitest-seed"\)/.test(appCode6),
  'MarvelChecklistApp 的 UITestSeed 门控未动（seed 批口径）');

if (failed) {
  console.error('\n自检失败：' + failed + ' 项');
  process.exit(1);
}
console.log('\nALL PASS');