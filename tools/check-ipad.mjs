/* iPad 适配自测（2026-12-19 任务书）。
 *
 * 本机没有 Swift 工具链，iPad 布局只能靠 CI 编译 + 模拟器截图核对；这个脚本把
 * 「工程是通用 App / 列数随宽度 / 五个 tab 铺满 / 详情双栏 / 控制条 44pt 不放大 /
 * CI 有 iPad 截图 job」这几条钉在源码上，改坏了就红。
 *
 * 列数用「把 Layout.swift 里的纯函数体当 JS 跑」来验，不是数注释：
 * 这几个函数只写 if + return 常量，iPhone（393）/ iPad 竖屏（768）/ 横屏（1024/1366）
 * 的返回值必须分别是 3/5/6/6。
 *
 * 用法：node tools/check-ipad.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const read = (p) => fs.readFileSync(path.join(root, 'MarvelChecklist', p), 'utf8');
const readRel = (p) => fs.readFileSync(path.join(root, p), 'utf8');

let bad = 0;
const say = (...a) => console.log(a.join(' '));
const ok = (name, cond, extra) => {
  say((cond ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!cond) bad++;
};

const pbx = readRel('MarvelChecklist.xcodeproj/project.pbxproj');
const plist = read('Info.plist');
const app = read('MarvelChecklistApp.swift');
const layout = read('Layout.swift');

/* ===== ① 工程：通用 App ===== */
say('\n① 工程改为通用 App（iPhone + iPad）');
const fam12 = (pbx.match(/TARGETED_DEVICE_FAMILY = "1,2";/g) || []).length;
ok('app + UI 测试两个 target 的 Debug/Release 共 4 处都是 "1,2"', fam12 === 4, `实际 ${fam12}`);
ok('没有残留 TARGETED_DEVICE_FAMILY = 1;', !/TARGETED_DEVICE_FAMILY = 1;/.test(pbx));
ok('Info.plist 有 UISupportedInterfaceOrientations~ipad', /UISupportedInterfaceOrientations~ipad/.test(plist));
const ipadOri = plist.slice(plist.indexOf('UISupportedInterfaceOrientations~ipad'));
for (const o of ['UIInterfaceOrientationPortrait', 'UIInterfaceOrientationPortraitUpsideDown',
  'UIInterfaceOrientationLandscapeLeft', 'UIInterfaceOrientationLandscapeRight']) {
  ok('iPad 方向含 ' + o, ipadOri.includes(o));
}
ok('iPad 上 AppDelegate 放开方向（.pad → all）',
  /userInterfaceIdiom == \.pad \{ return \.all \}/.test(app));
ok('iPhone 的竖屏闸门没动（PlayerOrientation.allowLandscape ? .allButUpsideDown : .portrait）',
  /return PlayerOrientation\.allowLandscape \? \.allButUpsideDown : \.portrait/.test(app));
ok('Layout.swift 进了 target（BuildFile + FileReference + Sources）',
  (pbx.match(/A1B2C3D4E5F6000011000001/g) || []).length === 3
  && (pbx.match(/A1B2C3D4E5F6000011000002/g) || []).length === 2);

/* ===== ② 版式常量（把纯函数当 JS 跑） ===== */
say('\n② 版式常量与列数');
const consts = {};
for (const m of layout.matchAll(/static let (\w+): CGFloat = ([\d.]+)/g)) consts[m[1]] = Number(m[2]);
ok('contentMaxWidth = 1180（网页版 .view 上限）', consts.contentMaxWidth === 1180, String(consts.contentMaxWidth));
ok('wideMinWidth = 700 / midMinWidth = 1000',
  consts.wideMinWidth === 700 && consts.midMinWidth === 1000,
  `${consts.wideMinWidth}/${consts.midMinWidth}`);
ok('手机边距 16 / 宽屏边距 32',
  consts.phoneHPadding === 16 && consts.wideHPadding === 32,
  `${consts.phoneHPadding}/${consts.wideHPadding}`);

const bodyOf = (name) => {
  const start = layout.indexOf(`static func ${name}(`);
  if (start < 0) return null;
  const open = layout.indexOf('{', start);
  let depth = 0;
  for (let i = open; i < layout.length; i++) {
    if (layout[i] === '{') depth++;
    else if (layout[i] === '}') {
      depth--;
      if (depth === 0) return layout.slice(open + 1, i);
    }
  }
  return null;
};
/* 只支持「if 比较 { return 常量 } + return 常量」的函数体：正是本文件的写法。 */
const evalAt = (name, width) => {
  const body = bodyOf(name);
  if (body == null) return null;
  if (/CGFloat|Int\(|min\(|max\(|let /.test(body)) return null;
  let js = body;
  /* Swift 的 if 不带括号，转成 JS 需要补上（本文件的函数只有 if + return 常量）。 */
  js = js.replace(/if\s+([^{}\n]+)\{/g, 'if ($1) {');
  for (const [k, v] of Object.entries(consts)) js = js.split(k).join(String(v));
  try {
    return new Function('width', js)(width);
  } catch {
    return null;
  }
};
const expect = (fn, table) => {
  for (const [w, want] of table) {
    const got = evalAt(fn, w);
    ok(`${fn}(${w}) = ${want}`, got === want, `实际 ${got}`);
  }
};
expect('posterColumns', [[393, 3], [430, 3], [768, 5], [834, 5], [1024, 6], [1366, 6]]);
expect('topicColumns', [[393, 1], [768, 2], [1024, 3], [1366, 3]]);
expect('statColumns', [[393, 3], [768, 6]]);
expect('badgeColumns', [[393, 4], [768, 8]]);
expect('hPadding', [[393, 16], [768, 32]]);
ok('isWide(393) = false（iPhone 单栏）', evalAt('isWide', 393) === false);
ok('isWide(768) = true（iPad 竖屏双栏）', evalAt('isWide', 768) === true);

/* 单卡宽度：手机 3 列必须与改造前 (宽 - 32 - 20)/3 完全一致（113.67），不许悄悄变窄。 */
const oldPhone = (393 - 32 - 20) / 3;
const newPhone = (Math.min(393, consts.contentMaxWidth) - consts.phoneHPadding * 2 - 10 * 2) / 3;
ok('手机单卡宽度与改造前一致（≈113.67）', Math.abs(newPhone - oldPhone) < 0.01,
  `${newPhone.toFixed(3)} vs ${oldPhone.toFixed(3)}`);
ok('Layout.posterWidth 走 contentMaxWidth + hPadding + 72 下限',
  /min\(pageWidth, contentMaxWidth\)/.test(layout) && /hPadding\(pageWidth\) \* 2/.test(layout)
  && /max\(72, usable/.test(layout));

/* ===== ③ 五个 tab 铺满 ===== */
say('\n③ 五个 tab 铺满宽度');
const tabs = {
  '推荐（HotView）': 'HotView.swift',
  '我的片单（WatchlistView）': 'WatchlistView.swift',
  '专题（TopicsView）': 'TopicsView.swift',
  '点播（VodTabView）': 'VodTabView.swift',
  '我的（MineView）': 'MineView.swift',
};
for (const [label, file] of Object.entries(tabs)) {
  const src = read(file);
  ok(label + ' 读页面宽度', /readPageWidth\(into: \$pageWidth\)/.test(src));
  ok(label + ' 左右边距按宽度', /padding\(\.horizontal, Layout\.hPadding\(pageWidth\)\)/.test(src));
  ok(label + ' 内容上限 1180 居中（.contentColumn）', /\.contentColumn\(\)/.test(src));
}
ok('HotView 海报墙列数随宽度（Layout.posterColumns）',
  /count: Layout\.posterColumns\(pageWidth\)/.test(read('HotView.swift')));
const vodSrc = read('VodTabView.swift');
ok('点播海报墙列数随宽度', /count: vodColumns/.test(vodSrc) && /Layout\.posterColumns\(pageWidth\)/.test(vodSrc));
ok('点播单卡宽度按页面算（不再 UIScreen 写死）',
  /Layout\.posterWidth\(pageWidth: pageWidth, columns: vodColumns, spacing: 10\)/.test(vodSrc)
  && !/UIScreen\.main\.bounds\.width - 32 - 20/.test(vodSrc));
ok('专题目录卡 1/2/3 列', /count: Layout\.topicColumns\(pageWidth\)/.test(read('TopicsView.swift')));
const mineSrc = read('MineView.swift');
ok('「我的」统计 3/6 列', /count: Layout\.statColumns\(pageWidth\)/.test(mineSrc));
ok('「我的」徽章 4/8 列', /count: Layout\.badgeColumns\(pageWidth\)/.test(mineSrc));

/* ===== ④ 详情双栏 ===== */
say('\n④ 详情页 iPad 双栏');
const homeDetail = read('HomeDetailView.swift');
ok('影片详情按宽度切单 / 双栏', /Layout\.isWide\(pageWidth\) \{ wideBody \} else \{ narrowBody \}/.test(homeDetail));
ok('影片详情有 wideBody / narrowBody',
  /private var wideBody: some View/.test(homeDetail) && /private var narrowBody: some View/.test(homeDetail));
const homeWide = homeDetail.slice(homeDetail.indexOf('private var wideBody'), homeDetail.indexOf('private var title: String'));
ok('双栏左列 = 海报信息 + why + 简介 + 操作',
  ['header', 'whyBlock', 'introBlock', 'actionArea'].every((k) => homeWide.includes(k)));
ok('双栏右列 = 逐集面板 + 在线播放',
  homeWide.includes('episodeCard') && homeWide.includes('playbackCard'));
const homeNarrow = homeDetail.slice(homeDetail.indexOf('private var narrowBody'), homeDetail.indexOf('private var wideBody'));
const order = ['header', 'episodeCard', 'playbackCard', 'whyBlock', 'introBlock', 'actionArea']
  .map((k) => homeNarrow.indexOf(k));
ok('手机单栏顺序与改造前一致（header → 逐集 → 在线播放 → why → 简介 → 操作）',
  order.every((v, i) => v >= 0 && (i === 0 || v > order[i - 1])), order.join(','));
ok('点播详情同样双栏',
  /private var wideBody: some View/.test(vodSrc) && /private var narrowBody: some View/.test(vodSrc)
  && /Layout\.isWide\(pageWidth\) \{ wideBody \} else \{ narrowBody \}/.test(vodSrc));

/* ===== ⑤ 播放器控制条 ===== */
say('\n⑤ 播放器控制条（44pt、不按设备放大）');
const player = read('VodPlayback.swift');
ok('playerChip 仍是 44pt 触控目标', /\.frame\(minWidth: 44, minHeight: 44\)/.test(player));
ok('控制条没有按设备缩放的写法（无 scaleEffect / UIScreen）',
  !/\.scaleEffect\(/.test(player) && !/UIScreen\.main\.bounds/.test(player));
for (const id of ['player-danmaku-status', 'player-cast-toggle', 'player-danmaku-toggle',
  'player-fill-toggle', 'player-fullscreen-toggle']) {
  ok('控制条锚点仍在：' + id, player.includes(id));
}
ok('应用工具栏独立且在安全区，iPad 不强制旋转',
  player.includes('playerToolbar(wide: wide)') && player.includes('userInterfaceIdiom == .phone') && player.includes('player-close'));

/* ===== ⑥ CI 与 UI 测试 ===== */
say('\n⑥ CI 加 iPad 模拟器截图');
const wf = readRel('.github/workflows/screenshots.yml');
ok('有 screenshots-ipad job', /\n  screenshots-ipad:/.test(wf));
ok('用 iPad 模拟器 + 最新系统', /name=iPad Pro 11-inch \(M4\),OS=latest/.test(wf));
ok('只跑 testIpadLayout', /-only-testing:MarvelChecklistUITests\/ScreenshotTests\/testIpadLayout/.test(wf));
ok('上传 ui-screenshots-ipad 产物', /name: ui-screenshots-ipad/.test(wf));
ok('PR 触发路径仍包含 MarvelChecklist / tools',
  /'MarvelChecklist\/\*\*'/.test(wf) && /'tools\/\*\*'/.test(wf));
const shotTests = readRel('MarvelChecklistUITests/ScreenshotTests.swift');
ok('有 testIpadLayout()', /func testIpadLayout\(\)/.test(shotTests));
ok('拍首页', shotTests.includes('"ipad-01-home"'));
ok('拍播放器控制条', shotTests.includes('"ipad-07-player-controls"'));
ok('五个 tab 都有对应截图', ['"ipad-02-watchlist"', '"ipad-03-topics"', '"ipad-04-vod"', '"ipad-05-mine"']
  .every((s) => shotTests.includes(s)));
ok('详情双栏截图（拿不到源时如实标 unavailable）',
  shotTests.includes('"ipad-06-detail"') && shotTests.includes('"ipad-06-detail-unavailable"'));
ok('主 tour 与既有 shot 名未动',
  /func testScreenshotTour\(\)/.test(shotTests) && shotTests.includes('"01-recommend"')
  && shotTests.includes('"09d-vod-sources-tvbox"'));

/* ===== ⑦ 红线 ===== */
say('\n⑦ 红线');
ok('-uitest-player 只在启动参数门控里出现一次',
  (app.match(/CommandLine\.arguments\.contains\("-uitest-player"\)/g) || []).length === 1);
const urls = (src) => [...src.matchAll(/https?:\/\/[^\s"'`)<>]+/g)].map((m) => m[0]);
const layoutUrls = urls(layout);
ok('Layout.swift 不碰网络 / 存储', layoutUrls.length === 0
  && !/URLSession|UserDefaults|VodSource|Danmaku/.test(layout));
ok('播放器截图钩子只用 example.test 假地址',
  urls(app).every((u) => u.includes('example.test')), urls(app).join(','));
ok('ScreenshotTests 没有真实域名',
  urls(shotTests).every((u) => u.includes('example.test')));

say('');
say(bad === 0 ? '全部通过' : `失败 ${bad} 项`);
process.exit(bad === 0 ? 0 : 1);
