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
const read = (f) => fs.readFileSync(path.join(root, 'MarvelChecklist', f), 'utf8');
const readRel = (f) => fs.readFileSync(path.join(root, f), 'utf8');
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
ok(/static func defaultStyle\(for size: CGFloat\) -> Font\.TextStyle/.test(scaledCode), '有字号 → 语义档映射');
ok(/case 13:\s+return \.footnote/.test(scaledCode), '13 → .footnote（小字放大更猛的那条曲线）');
ok(!/extension Font \{/.test(scaledCode), '没有 extension Font 的死代码形态');

console.log('\n② 根视图上限：闭区间 ...accessibility3');
const appSrc = read('MarvelChecklistApp.swift');
ok(/\.dynamicTypeSize\(\.\.\.DynamicTypeSize\.accessibility3\)/.test(codeOf(appSrc)),
  'RootView 上挂了 .dynamicTypeSize(...accessibility3)');
ok(!/\.\.<DynamicTypeSize/.test(codeOf(appSrc)), '没有误写成半开区间 ..<（会把 AX3 排除）');
ok(/\.preferredColorScheme\(\.dark\)\n\s*[\s\S]{0,600}?\.dynamicTypeSize\(\.\.\.DynamicTypeSize\.accessibility3\)/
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

console.log('\n④ 试水：仅一处换成 scaledFont，固定字号净不增');
ok(/\.scaledFont\(13\)\s*\/\* B 档批次 0 试水/.test(read('MineView.swift')), 'MineView 的 row(title:) 是试水点（带标记注释）');
ok(/Text\(title\)\n\s*\.scaledFont\(13\)/.test(codeOf(read('MineView.swift'))), '试水点在 Text(title) 上');
const scaledUse = countIn(/\.scaledFont\(/g);
ok(scaledUse === 1, `全工程 scaledFont 使用 ${scaledUse} 处（批次 0 只试水一处）`);
/* 代码里的 `.system(size:`（不含注释）：HEAD 是 301。本批 MineView −1、ScaledFont 自身实现 +1，
 * 所以总数仍是 301；扣掉 ScaledFont 自己那一行，业务代码应为 300。 */
const fixedAll = countIn(/\.system\(size:/g);
ok(fixedAll === 301, `固定字号（含注释外的全部代码）${fixedAll} 处（HEAD 301：业务 −1 + 新文件实现 +1）`);
const fixedBiz = fixedAll - (codeOf(read('ScaledFont.swift')).match(/\.system\(size:/g) || []).length;
ok(fixedBiz === 300, `业务视图固定字号 ${fixedBiz} 处（基线 301，本批只减 1）`);
ok(!/\.system\(size: 9[,)\s]/.test(all.map((x) => x.src).join('\n')), '9pt 仍是 0（A 档成果没回退）');

console.log('\n⑤ A 档成果不回退');
ok(/static let dimText = Color\(white: 0\.61\)/.test(read('Theme.swift')) &&
   /static let redText = Color\(red: 0\.98, green: 0\.45, blue: 0\.46\)/.test(read('Theme.swift')),
  'Theme.dimText / redText 仍在');
ok(/\.frame\(width: 44, height: 44\)/.test(codeOf(read('ItemRowView.swift'))), 'ItemRowView 打卡热区仍是 44×44');
ok((codeOf(read('VodTabView.swift')).match(/\.frame\(minWidth: 44, minHeight: 44\)/g) || []).length === 1,
  'VodTabView「搜索」按钮 44×44 未被回退');

console.log('\n⑥ 红线：13 处 frame(height:) 与 lineLimit / fixedSize / minimumScaleFactor 计数不减');
const allSrc = all.map((x) => x.src).join('\n');
const heightFrames = all.reduce((n, x) => n + (x.src.match(/\.frame\(height: /g) || []).length, 0);
ok(heightFrames === 13, `固定 frame(height:) ${heightFrames} 处（批次 0 不改，分类表见回执）`);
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
ok((ax3Test.match(/"ax3-/g) || []).length === 5, '截 5 个 key 屏（ax3- 前缀）');
ok(!/ScreenshotTests/.test(codeOf(ax3Test)), 'AX3 测试不依赖 ScreenshotTests 的私有工具');
const shotTests = readRel('MarvelChecklistUITests/ScreenshotTests.swift');
ok(/func testScreenshotTour\(\)/.test(shotTests), 'ScreenshotTests.swift 原测试仍在（未改动）');
ok(!/ax3/i.test(shotTests), 'ScreenshotTests.swift 里没有塞 AX3 的东西');

if (failed) {
  console.error('\n自检失败：' + failed + ' 项');
  process.exit(1);
}
console.log('\nALL PASS');