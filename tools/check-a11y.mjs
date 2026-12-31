/* 2026-12-08 第十六批 A 档自检：文字对比度 / VoiceOver 标签 / 44pt 热区 / 打卡触觉。
 *
 * A 档只改视觉与无障碍层，业务逻辑一行不动。本机没有模拟器，所以这里守**可静态判定**的部分：
 *   · 两支配色常量存在、取值就是算过对比度的那两个，Theme.red / Theme.dim 原值不动；
 *   · 文字前景用 dimText / redText，图标 / tint / 底色继续用 dim / red；
 *   · 没有 9pt 文字（HIG 下限 11pt）；
 *   · 仅图标按钮有 VoiceOver 标签，且列表行打卡标签**不带**详情页那对原文（避免 UI 测试定位串味）；
 *   · 五个小热区内部有 44×44 frame + contentShape；
 *   · 触觉只在 ProgressStore.toggle 的「勾上」分支，toggleEpisode 不加。
 *
 * 用法：node tools/check-a11y.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const read = (f) => fs.readFileSync(path.join(process.cwd(), 'MarvelChecklist', f), 'utf8').replace(/\r\n/g, '\n');

/* 只留代码：去掉行注释与块注释，避免注释里提到的字样把负面断言误红 */
const codeOf = (src) => src
  .replace(/\/\*[\s\S]*?\*\//g, '')
  .replace(/^\s*\/\/.*$/gm, '');

let failed = 0;
const ok = (c, msg) => {
  console.log((c ? '✓ ' : '✗ ') + msg);
  if (!c) failed++;
};

const theme = read('Theme.swift');
const library = read('Library.swift');
const itemRow = read('ItemRowView.swift');
const watch = read('WatchlistView.swift');
const shelf = read('ShelfView.swift');
const hot = read('HotView.swift');
const vodTab = read('VodTabView.swift');
const vodSources = read('VodSourcesView.swift');
const homeDetail = read('HomeDetailView.swift');
const all = [...fs.readdirSync(path.join(process.cwd(), 'MarvelChecklist'))
  .filter((f) => f.endsWith('.swift'))]
  .map((f) => ({ f, src: read(f) }));

console.log('① Theme：两支配色常量 + 原值不动');
ok(/static let dimText = adaptive\(UIColor\(white: 0\.61, alpha: 1\)/.test(theme), 'dimText = white 0.61');
ok(/static let redText = adaptive\(UIColor\(red: 0\.98, green: 0\.45, blue: 0\.46, alpha: 1\)/.test(theme), 'redText = (0.98, 0.45, 0.46)');
ok(/static let red = Color\(red: 0\.902, green: 0\.141, blue: 0\.161\)/.test(theme), 'Theme.red 定义未动');
ok(/static let dim = adaptive\(UIColor\(white: 0\.45, alpha: 1\)/.test(theme), 'Theme.dim 定义未动');

console.log('\n② 文字前景已换成文字专用色，图标 / tint / 底色仍用原色');
const dimTextUse = all.reduce((n, x) => n + (x.src.match(/Theme\.dimText/g) || []).length, 0);
const redTextUse = all.reduce((n, x) => n + (x.src.match(/Theme\.redText/g) || []).length, 0);
ok(dimTextUse > 90, `dimText 引用 ${dimTextUse} 处（>90）`);
ok(redTextUse > 15, `redText 引用 ${redTextUse} 处（>15）`);
ok(/\.tint\(Theme\.redText\)/.test(codeOf(read('MarvelChecklistApp.swift'))), 'tab tint 使用高对比度 Theme.redText');
ok(/ProgressView\(\)\.scaleEffect\(0\.6\)\.tint\(Theme\.dim\)/.test(codeOf(homeDetail)),
  'ProgressView 仍用 Theme.dim（非文字）');
ok(/\.background\(done \? Theme\.cardHi : Theme\.red\)/.test(codeOf(homeDetail)),
  '详情页打卡按钮底色仍用 Theme.red（白字压红底）');
ok(/\.background\(currentSeason == s\.n \? Theme\.red : Theme\.cardHi\)/.test(codeOf(homeDetail)),
  '季 chip 选中底色仍用 Theme.red');
ok(/\.foregroundColor\(done \? Theme\.red : Theme\.dim\)/.test(codeOf(itemRow)),
  '打卡圆圈图标仍用 red / dim（非文字）');

/* 角标是「提亮色当前景 + 原色@0.14 当底色」唯一正确的组合。
 * 前景与底色若共用一个变量，底色会跟着一起变亮，净对比度等于没改。 */
ok(/\.foregroundColor\(isMust \? Theme\.redText : Theme\.sub\)/.test(codeOf(itemRow)),
  'tierBadge 前景用提亮色 redText / sub');
ok(/\.background\(\(isMust \? Theme\.red : Theme\.dim\)\.opacity\(0\.14\)\)/.test(codeOf(itemRow)),
  'tierBadge 背景用原色 red / dim（前景提亮色）');
ok(!/let tint = item\.tier/.test(codeOf(itemRow)), 'tierBadge 不再用同一个变量兼作前景与底色');
ok(!/private func statusColor/.test(codeOf(vodSources)), 'statusColor 已拆成 statusFg / statusBg');
ok(/private func statusFg\(_ st: VodStatus\) -> Color/.test(codeOf(vodSources)) &&
  /private func statusBg\(_ st: VodStatus\) -> Color/.test(codeOf(vodSources)),
  'statusFg / statusBg 两支都在');
ok(/\.foregroundColor\(statusFg\(st\)\)/.test(codeOf(vodSources)) &&
  /\.background\(statusBg\(st\)\.opacity\(0\.14\)\)/.test(codeOf(vodSources)),
  'statusBadge 前景 / 底色分别取自两支');
ok(/case \.invalid: return Theme\.red\n\s*case \.checking: return Theme\.dim\n\s*case \.unknown: return Theme\.dim/
  .test(codeOf(vodSources)), 'statusBg 的 invalid / checking / unknown 用原色 red / dim');
ok(/case \.invalid: return Theme\.redText\n\s*case \.checking: return Theme\.sub\n\s*case \.unknown: return Theme\.dimText/
  .test(codeOf(vodSources)), 'statusFg 的 invalid / checking / unknown 用提亮色 redText / sub / dimText');
ok(/\.background\(\(o == \.subscription \? Theme\.orange : Theme\.dim\)\.opacity\(0\.14\)\)/.test(codeOf(vodSources)),
  'originBadge 底色用原色 dim（不是 sub）');

console.log('\n③ 字号：工程内没有 9pt 文字');
const ninePt = all.filter((x) => /\.system\(size: 9[,)\s]/.test(x.src)).map((x) => x.f);
ok(ninePt.length === 0, `9pt 残留 ${ninePt.length} 个文件${ninePt.length ? '：' + ninePt.join(', ') : ''}`);
/* S7（p16 B 档拍板）：10pt 与 9pt 同属 HIG 违规（下限 11pt），93 处并入 B 档对应批次，
 * 一次改成 scaledFont(11)。批次 2 已改 WatchlistView 7 处、批次 3 已改 HotView 19 处、
 * 批次 4 已改 HomeDetailView 26 处、批次 5 已改 VodTabView 22 处、批次 6 收尾 19 处 → 剩 0。 */
const tenPt = all.reduce((n, x) => n + (codeOf(x.src).match(/\.system\(size: 10[,)\s]/g) || []).length, 0);
const tenFiles = all.filter((x) => /\.system\(size: 10[,)\s]/.test(codeOf(x.src))).map((x) => x.f);
ok(tenPt === 0, `10pt 剩 ${tenPt} 处（批次 6 后应 0 = 93 − 7 − 19 − 26 − 22 − 19）${tenPt ? '：' + tenFiles.join(', ') : ''}`);
ok(/\.scaledFont\(11, weight: \.bold\)/.test(codeOf(hot)), 'HotCard 的 ✓ 角标 11pt（批次 3 走 scaledFont）');
ok(/Text\("已查 [\s\S]{0,80}?\.scaledFont\(13\)/.test(codeOf(vodTab)), '空结果文案 13pt（批次 5 走 scaledFont，字号不变）');
/* B 档批次 1 起 badgeSize 由 @ScaledMetric 派生，但下限必须夹住：
 * 小档位下 @ScaledMetric 会返回比基准更小的数，不能把 A 档刚补到 11pt 的角标缩回去。 */
ok(/private var badgeSize: CGFloat \{ max\(11, large \? badgeBase : badgeBase - 1\) \}/.test(codeOf(itemRow)),
  'ItemRowView.badgeSize 用 max(11, …) 夹下限（小行 11 / 大行 12，任何档位 ≥ 11pt）');

console.log('\n④ VoiceOver 标签');
const labelLines = all.reduce((n, x) => n + (x.src.match(/\.accessibilityLabel\(/g) || []).length, 0);
ok(labelLines >= 8, `accessibilityLabel ${labelLines} 处（≥8）`);
ok((codeOf(itemRow).match(/打卡：标记已看/g) || []).length === 1, 'ItemRowView 打卡圆圈有「打卡：」前缀标签');
ok((codeOf(watch).match(/打卡：标记已看/g) || []).length === 1, 'WatchlistView 打卡圆圈有「打卡：」前缀标签');
ok((codeOf(shelf).match(/打卡：标记已看/g) || []).length === 1, 'ShelfView 打卡圆圈有「打卡：」前缀标签');
ok((codeOf(watch).match(/\.accessibilityAddTraits\(done \? \.isSelected : \[\]\)/g) || []).length === 1,
  'WatchlistView 打卡圆圈带选中特征');
ok(/\.accessibilityLabel\("从片单移除"\)/.test(codeOf(watch)), 'xmark 有「从片单移除」标签');
ok((codeOf(hot).match(/\.accessibilityLabel\("清除搜索"\)/g) || []).length === 1, 'HotView 清除搜索有标签');
ok((codeOf(vodTab).match(/\.accessibilityLabel\("清除搜索"\)/g) || []).length === 1, 'VodTabView 清除搜索有标签');
ok((codeOf(watch).match(/\.accessibilityLabel\("清除搜索"\)/g) || []).length === 1, 'WatchlistView 清除搜索有标签');
ok(/\.accessibilityLabel\("新增点播源"\)/.test(codeOf(vodSources)), '工具栏 + 有「新增点播源」标签');

/* 详情页那个按钮靠文字标签定位：不能被加 accessibilityLabel，也不能被改文案 */
const detailBtn = codeOf(homeDetail).slice(codeOf(homeDetail).indexOf('Text(done ? "取消已看" : "标记已看")'));
ok(/^Text\(done \? "取消已看" : "标记已看"\)/.test(detailBtn.trim()), '详情页打卡按钮文案未动');
ok(!/accessibilityLabel/.test(detailBtn.slice(0, 400)), '详情页打卡按钮没加相同标签（UI 测试锚点不串味）');

console.log('\n⑤ 44×44 热区');
const clearFrame = /\.frame\(width: 44, height: 44\)\n\s*\.contentShape\(Rectangle\(\)\)\n\s*\}\n\s*\.buttonStyle\(\.plain\)/;
ok(clearFrame.test(codeOf(hot)), 'HotView 清除搜索 44×44 + contentShape 在 label 内');
ok(clearFrame.test(codeOf(vodTab)), 'VodTabView 清除搜索 44×44');
ok(clearFrame.test(codeOf(watch)), 'WatchlistView 清除搜索 44×44');
ok(/\.foregroundColor\(done \? Theme\.red : Theme\.dim\)\n\s*\.frame\(width: 44, height: 44\)/.test(codeOf(watch)),
  'WatchlistView 打卡圆圈 44×44');
ok(/\.scaledFont\(11, weight: \.bold\)\n\s*\.foregroundColor\(Theme\.dim\)\n\s*\.frame\(width: 44, height: 44\)/.test(codeOf(watch)),
  'WatchlistView 删除按钮 44×44（padding(6) 已换成 frame，字号走 scaledFont）');
ok(!/\.padding\(6\)\n\s*\}\n\s*\.buttonStyle\(\.plain\)\n\s*\.accessibilityLabel\("从片单移除"\)/.test(codeOf(watch)),
  '删除按钮不再靠 padding(6) 凑热区');
/* 已合规的别重复加 */
ok((codeOf(itemRow).match(/\.frame\(minWidth: 44, minHeight: 44\)/g) || []).length === 1,
  'ItemRowView 打卡圆圈只有一个 min 44×44（没重复加，也没写死）');
ok(/\.padding\(8\)\n\s*\}\n\s*\.buttonStyle\(\.plain\)\n\s*\.accessibilityLabel/.test(codeOf(shelf)), 'ShelfView 圆圈仍是 padding 凑的热区（没动）');

console.log('\n⑥ 打卡触觉');
const toggle = codeOf(library).slice(codeOf(library).indexOf('func toggle(_ listKey'), codeOf(library).indexOf('static func nowMs'));
ok(/if !wasDone \{\s*\n\s*FireworksCenter\.shared\.fire\(at: point\)\s*\n\s*UIImpactFeedbackGenerator\(style: \.medium\)\.impactOccurred\(\)/.test(toggle),
  '触觉在 toggle 的 !wasDone 分支，紧跟烟花');
ok((codeOf(library).match(/UIImpactFeedbackGenerator/g) || []).length === 1, '触觉只出现一次（取消勾选不震）');
const epToggle = codeOf(library).slice(codeOf(library).indexOf('func toggleEpisode'));
ok(!/UIImpactFeedbackGenerator/.test(epToggle), 'toggleEpisode 未加触觉');
ok(/^import (Foundation\nimport Combine\nimport UIKit|UIKit)/m.test(library) || /\nimport UIKit\n/.test(library), 'Library.swift 显式 import UIKit');

console.log('\n⑦ 文案与红线');
ok(/覆盖会清空本机现有的全部片单和打卡记录，无法撤销/.test(codeOf(read('MineView.swift'))),
  '「覆盖本机」写清了后果');
ok(/Button\("覆盖本机", role: \.destructive\)/.test(codeOf(read('MineView.swift'))), '覆盖按钮仍是 destructive 且没加二次确认');
const ids = all.reduce((n, x) => n + (x.src.match(/\.accessibilityIdentifier\(/g) || []).length, 0);
ok(ids >= 28, `accessibilityIdentifier ${ids} 处（HEAD 基线 28，UITests 另有 1；未删锚点）`);

console.log('\n⑧ 补充批：占位首字 / 搜索按钮热区 / 32pt');
const vodPlayback = read('VodPlayback.swift');
/* 占位块里的片名首字是可读文字（不是装饰图标）：dim on cardHi 只有 2.67，
 * 即使按「大号字 3:1」也不达标；dimText 是 4.60。 */
/* B 档批次 1 起字号走 scaledFont(unscaled: placeholderSize)（派生值，不再二次缩放），色要求不变：仍是 dimText。 */
ok(/\.scaledFont\(unscaled: placeholderSize, weight: \.semibold\)\n\s*\.foregroundColor\(Theme\.dimText\)/
  .test(codeOf(itemRow)), 'ItemRowView 首字占位块用 dimText + scaledFont(unscaled: placeholderSize)');
ok(/\.scaledFont\(20, weight: \.semibold\)\n\s*\.foregroundColor\(Theme\.dimText\)/
  .test(codeOf(hot)), 'HotCard 首字占位块用 dimText（原 dim 2.67:1；批次 3 走 scaledFont）');
/* 图标与 emoji 不受前景对比度约束，仍用 dim。
 * 批次 6 起占位 emoji 的字号走 scaledFont(22)（文字字号跟随系统），颜色口径不变。 */
ok(/\.foregroundColor\(Theme\.dim\)/.test(codeOf(itemRow)), 'chevron 图标仍用 Theme.dim（非文字）');
ok(/Text\("🎬"\)\.scaledFont\(22\)\.foregroundColor\(Theme\.dim\)/.test(codeOf(shelf)),
  'ShelfView 占位 emoji 仍用 Theme.dim（非文字；批次 6 字号走 scaledFont(22)）');

/* 搜索是文字按钮，主控方上一轮只扫了「仅图标按钮」，漏了它；
 * 用 minWidth / minHeight 而不是固定宽高，文案不会被压变形。 */
ok(/\.foregroundColor\(Theme\.redText\)\n\s*\.frame\(minWidth: 44, minHeight: 44\)\n\s*\.contentShape\(Rectangle\(\)\)\n\s*\.buttonStyle\(\.plain\)/
  .test(codeOf(vodTab)), 'VodTabView「搜索」文字按钮 44×44 热区');
ok((codeOf(vodTab).match(/\.frame\(minWidth: 44, minHeight: 44\)/g) || []).length === 1,
  '搜索按钮只有一个 minWidth/minHeight 44（没重复加）');

/* 28pt 正好卡在 HIG 最低值；32pt 是「高于最低值、不破五列网格」的折中 */
const allSrc = all.map((x) => x.src).join('\n');
ok(!/\.frame\(height: 28\)/.test(allSrc), '工程内没有 28pt 固定高（已提到 32）');
ok(/\.frame\(maxWidth: \.infinity\)\n\s*\.frame\(minHeight: 32\)/.test(codeOf(vodTab)),
  'VodTabView 剧集按钮 minHeight 32（批次 5 改 min，宽度仍 maxWidth: .infinity）');
ok(/\.frame\(maxWidth: \.infinity\)\n\s*\.frame\(minHeight: 32\)/.test(codeOf(homeDetail)),
  'HomeDetailView 剧集按钮 minHeight 32（批次 4 改 min，宽度仍 maxWidth: .infinity）');
ok((codeOf(vodPlayback).match(/\.frame\(minHeight: 44\)/g) || []).length >= 3,
  'VodPlayback 投屏三胶囊 minHeight 44pt');
/* 红线：不许靠删约束假装修好。两处剧集按钮均已改 minHeight（批次 4 HomeDetailView、
 * 批次 5 VodTabView），lineLimit + minimumScaleFactor 前缀一律保留。 */
ok(/\.lineLimit\(1\)\n\s*\.minimumScaleFactor\(0\.7\)\n\s*\.frame\(maxWidth: \.infinity\)\n\s*\.frame\(minHeight: 32\)/
  .test(codeOf(vodTab)), 'VodTabView 剧集按钮的 lineLimit / minimumScaleFactor 未被删（minHeight 32）');
ok(/\.lineLimit\(1\)\n\s*\.minimumScaleFactor\(0\.7\)\n\s*\.frame\(maxWidth: \.infinity\)\n\s*\.frame\(minHeight: 32\)/
  .test(codeOf(homeDetail)), 'HomeDetailView 剧集按钮的 lineLimit / minimumScaleFactor 未被删（minHeight 32）');

if (failed) {
  console.error('\n自检失败：' + failed + ' 项');
  process.exit(1);
}
console.log('\nALL PASS');