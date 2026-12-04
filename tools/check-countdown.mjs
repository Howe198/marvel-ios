import fs from "node:fs";
import path from "node:path";

/* 第六批第 4 步的自测：倒计时口径 + 首页 hero 不得回退既有功能。
 * 本机没有 macOS / Xcode，Swift 跑不起来，所以这里做两件事：
 *   1. 用 JS 镜像 MarvelCountdown.remaining 的算法，覆盖跨天 / 到点 / 已过 / 秒级边界；
 *   2. 静态检查 Swift 源码：定档年月日与小程序 RELEASE 一致、hero 没有常驻 Timer、
 *      搜索框仍在 hero 之前、热门网格与卡片可点没被拿掉。 */

let fails = 0;
const ok = (cond, name) => {
  if (cond) { console.log("  ok   " + name); }
  else { fails++; console.log("  FAIL " + name); }
};

const root = process.cwd();
const swift = fs.readFileSync(path.join(root, "MarvelChecklist/MarvelCountdown.swift"), "utf8");
const hot = fs.readFileSync(path.join(root, "MarvelChecklist/HotView.swift"), "utf8");
const library = fs.readFileSync(path.join(root, "MarvelChecklist/Library.swift"), "utf8");

// ---- 1. JS 镜像 ----
const TARGET = new Date(2026, 11, 16, 0, 0, 0).getTime();   // 与 lists.js RELEASE 同口径（本地时区）
function remaining(nowMs) {
  if (!(TARGET > nowMs)) return null;
  const total = Math.floor((TARGET - nowMs) / 1000);
  if (total <= 0) return null;
  return {
    days: Math.floor(total / 86400),
    hours: Math.floor((total % 86400) / 3600),
    minutes: Math.floor((total % 3600) / 60),
    seconds: total % 60,
  };
}

console.log("倒计时（镜像 MarvelCountdown.remaining）");
const cases = [
  ["2026-12-02 10:00:00 本地", new Date(2026, 11, 2, 10, 0, 0).getTime(), { days: 13, hours: 14, minutes: 0, seconds: 0 }],
  ["正好一年前 2025-12-16 00:00", new Date(2025, 11, 16, 0, 0, 0).getTime(), { days: 365, hours: 0, minutes: 0, seconds: 0 }],
  ["差 1 秒 2026-12-15 23:59:59", new Date(2026, 11, 15, 23, 59, 59).getTime(), { days: 0, hours: 0, minutes: 0, seconds: 1 }],
  ["差 1 分 2026-12-15 23:59:00", new Date(2026, 11, 15, 23, 59, 0).getTime(), { days: 0, hours: 0, minutes: 1, seconds: 0 }],
  ["差 1 小时 2026-12-15 23:00:00", new Date(2026, 11, 15, 23, 0, 0).getTime(), { days: 0, hours: 1, minutes: 0, seconds: 0 }],
];
for (const [name, now, want] of cases) ok(JSON.stringify(remaining(now)) === JSON.stringify(want), name + " → " + JSON.stringify(remaining(now)));

console.log("到点与之后必须隐藏（返回 null，不显示 0 / 负数）");
ok(remaining(TARGET) === null, "正好到点 2026-12-16 00:00:00");
ok(remaining(TARGET + 1000) === null, "到点后 1 秒");
ok(remaining(TARGET + 86400 * 30) === null, "到点后 30 天");

// ---- 2. Swift 源码静态检查 ----
console.log("定档日期与页面口径");
ok(/c\.year = 2026/.test(swift), "MarvelCountdown 年份 2026");
ok(/c\.month = 12/.test(swift), "MarvelCountdown 月份 12（12 月，不是 JS 的 11）");
ok(/c\.day = 16/.test(swift), "MarvelCountdown 日期 16");
ok(/c\.hour = 0\n\s+c\.minute = 0\n\s+c\.second = 0/.test(swift), "00:00:00 整点");
ok(/static let title = "复仇者联盟 5：毁灭之日"/.test(swift), "片名与小程序 shareTitle 一致");
ok(/static let releaseText = "2026-12-16 上映"/.test(swift), "卡面日期文案 2026-12-16");

// 若给了小程序目录，就直接跟 utils/lists.js 的 RELEASE 比
const mpIdx = process.argv.indexOf("--mp");
if (mpIdx > -1) {
  const mp = process.argv[mpIdx + 1];
  const lists = fs.readFileSync(path.join(mp, "utils/lists.js"), "utf8");
  const m = lists.match(/const RELEASE = new Date\((\d+),\s*(\d+),\s*(\d+),\s*(\d+),\s*(\d+),\s*(\d+)\)/);
  ok(!!m, "小程序 utils/lists.js 里找到 RELEASE 定义");
  if (m) {
    const [, y, mo, d, h, mi, s] = m.map(Number);
    ok(y === 2026 && mo === 11 && d === 16 && h === 0 && mi === 0 && s === 0,
       "小程序 RELEASE = " + y + "-" + (mo + 1) + "-" + d + " " + h + ":" + mi + ":" + s);
    ok(y === 2026 && mo + 1 === 12 && d === 16, "App 与小程序同一天（12-16）");
  }
}

console.log("首页 hero 的结构要求");
ok(/"home-countdown"/.test(hot), "倒计时卡有 accessibilityIdentifier home-countdown");
ok(/TimelineView\(\.periodic\(from: \.now, by: 1\)\)/.test(hot), "秒级刷新只走 TimelineView");
ok(!/Timer\.publish/.test(hot), "没有常驻 Timer.publish（不拖慢首页）");
ok(/private var heroHot/.test(hot) && /prefix\(8\)/.test(hot), "heroHot 只给背景墙取前 8");

// 第八批第 4 步：hero 改名 + 删掉「每周一换」单片区块，HotFocus 选片停用
ok(/Text\("近期热点"\)/.test(hot), "hero 左上角红标是「近期热点」");
ok(!/漫威主线/.test(hot), "hero 不再出现「漫威主线」");
ok(!/"home-hot-focus"/.test(hot), "已删掉 hero 下方独立的「近期热点 · 每周一换」区块");
ok(!/hotFocusCard|syncFocusPick|HotFocus\.pick/.test(hot), "HotFocus 选片调用全部停用");
ok(/static let releaseText = "2026-12-16 上映"/.test(swift), "hero 本体仍是复联 5 倒计时（日期未变）");
ok(!/douban\.com\/j\/search|subject_search/.test(hot), "hero 没有新增豆瓣请求接口");
ok(/heroIn \? 1 : 0/.test(hot), "入场只做一次淡入（heroIn 开关）");

const iSearch = hot.indexOf("                        searchBar");
const iHero = hot.indexOf("                            homeHero");
const iFailed = hot.indexOf("                            if viewState == .failed {");
ok(iSearch > -1 && iHero > -1 && iSearch < iHero, "搜索框仍在 hero 之前（搜索不被挤走）");
ok(iHero < iFailed, "hero 在失败横幅 / 板块列表之前");
ok(/suggestionList/.test(hot) && /vodRelayList/.test(hot), "第 3 步的搜索接力仍在");
ok(/func grid\(/.test(hot) && /HotCard\(item: it, land: l\)/.test(hot), "热门网格与可点卡片仍在");
ok(/NavigationLink \{\n\s+detail\(for: it, landed: l\)/.test(hot), "热点条每张卡可点进详情");
ok(/\.refreshable \{ await refresh\(force: true\) \}/.test(hot), "下拉刷新仍在");
ok(/HotCache\.save\(allPools\)/.test(hot), "缓存写全量池子（allPools）");

// 4.3：专题卡片的倒计时读 native-data.json 的 release，不再写死 2026-12-16
console.log("\n专题倒计时（ProgressStore.daysToRelease）");
ok(/static var daysToRelease: Int\?/.test(library), "daysToRelease 返回可选值");
ok(/DataStore\.shared\.data\?\.release/.test(library), "目标日读 native-data.release");
ok(!/year: 2026, month: 12, day: 16/.test(library), "不再硬编码 2026-12-16");
ok(/guard secs > 0 else \{ return nil \}/.test(library), "过期返回 nil（不显示 0 天）");
ok(/ceil\(secs \/ 86_400\)/.test(library), "公式仍是 ceil(秒/86400)");

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
