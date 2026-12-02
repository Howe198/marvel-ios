import fs from "node:fs";
import path from "node:path";

/* 第六批第 4 步（wan 2026-12-03 改法）自测：
 *   1. JS 镜像 HotFocus.weekKey（ISO 8601 周）与「周内固定」的挑选语义；
 *   2. 静态检查 Swift：新键只声明一次、周口径用 iso8601、池空不写缓存、首页仍是单部焦点卡。 */

let fails = 0;
const ok = (cond, name) => { if (cond) console.log("  ok   " + name); else { fails++; console.log("  FAIL " + name); } };

const root = process.cwd();
const focus = fs.readFileSync(path.join(root, "MarvelChecklist/HotFocus.swift"), "utf8");
const hot = fs.readFileSync(path.join(root, "MarvelChecklist/HotView.swift"), "utf8");

// ---- 1. ISO 8601 周（镜像 Swift） ----
function isoWeekKey(d) {
  const t = new Date(d.getTime());
  const day = (t.getDay() + 6) % 7;              // 周一 = 0
  t.setHours(0, 0, 0, 0);
  t.setDate(t.getDate() - day + 3);              // 该周的周四决定年份
  const year = t.getFullYear();
  const jan4 = new Date(year, 0, 4);
  const jan4Day = (jan4.getDay() + 6) % 7;
  const week1Mon = new Date(year, 0, 4 - jan4Day);
  const week = Math.round((t - week1Mon) / 604800000) + 1;
  return String(year).padStart(4, "0") + "-W" + String(week).padStart(2, "0");
}

console.log("ISO 周口径（周一开始，一年最后几天可能归到下一年的 W01）");
[
  ["2026-12-02 周三", new Date(2026, 11, 2), "2026-W49"],
  ["2026-11-30 周一", new Date(2026, 10, 30), "2026-W49"],
  ["2026-12-06 周日", new Date(2026, 11, 6), "2026-W49"],
  ["2026-12-07 周一", new Date(2026, 11, 7), "2026-W50"],
  ["2025-12-29 周一", new Date(2025, 11, 29), "2026-W01"],
  ["2027-01-01 周五", new Date(2027, 0, 1), "2026-W53"],
  ["2027-01-04 周一", new Date(2027, 0, 4), "2027-W01"],
].forEach(([name, d, want]) => ok(isoWeekKey(d) === want, name + " → " + isoWeekKey(d)));

// ---- 2. 「周内固定」语义（镜像 HotFocus.pick） ----
function makePick(pool, store, now) {
  const wk = isoWeekKey(now);
  if (store && store.week === wk) return store;
  if (!pool.length) return null;
  const f = pool[0];
  const p = { week: wk, id: f.id, title: f.title };
  return p;
}
const poolA = [{ id: "a", title: "A" }, { id: "b", title: "B" }];
const poolB = [{ id: "c", title: "C" }, { id: "d", title: "D" }];
const d1 = new Date(2026, 11, 2), d2 = new Date(2026, 11, 4), d3 = new Date(2026, 11, 7);

const p0 = makePick(poolA, null, d1);
ok(p0 && p0.id === "a" && p0.week === "2026-W49", "本周第一次打开：取池子第一条（最热）");
ok(makePick(poolB, p0, d2).id === "a", "同一周内池子变了也不换片（钉住 a）");
const p3 = makePick(poolB, p0, d3);
ok(p3 && p3.id === "c" && p3.week === "2026-W50", "跨周第一次打开：换成本周第一条 c");
ok(makePick([], null, d1) === null, "池子空且无缓存：返回 null，不钉空壳");
ok(makePick([], p0, d1).id === "a", "池子空但有本周缓存：继续用缓存（不闪没）");

// ---- 3. Swift 静态检查 ----
console.log("HotFocus.swift");
ok(/static let storageKey = "native_hot_focus_v1"/.test(focus), "新键名为 native_hot_focus_v1");
ok(/Calendar\(identifier: \.iso8601\)/.test(focus), "用 ISO 8601 日历");
ok(/\.yearForWeekOfYear/.test(focus) && /\.weekOfYear/.test(focus), "年用 yearForWeekOfYear，周用 weekOfYear");
ok(/if let cached = load\(\), cached.week == wk \{ return cached \}/.test(focus), "周内命中缓存直接返回");
ok(/guard let first = pool\.first else \{ return nil \}/.test(focus), "池空返回 nil");
ok(/struct HotFocusPick: Codable, Equatable/.test(focus), "选择结果可编码（落 UserDefaults）");

console.log("HotView.swift");
ok(/"home-hot-focus"/.test(hot), "焦点卡标识 home-hot-focus 仍在");
ok(/private func hotFocusCard\(_ pick: HotFocusPick\)/.test(hot), "焦点卡改成单部影片卡");
ok(!/ForEach\(heroHot\)/.test(hot), "不再横向铺 8 张（去掉了重复展示）");
ok(/syncFocusPick\(\)/.test(hot) && (hot.match(/syncFocusPick\(\)/g) || []).length >= 3, "bootstrap / 刷新后 / onAppear 三处同步");
ok(/Text\("每周一换 · 豆瓣热门"\)/.test(hot), "卡面写明「每周一换」");
ok(/lineLimit\(2\)/.test(hot), "片名最多 2 行");

const iSearch = hot.indexOf("                        searchBar");
const iHero = hot.indexOf("                            homeHero");
ok(iSearch > -1 && iHero > iSearch, "搜索框仍在 hero 之前");
ok(/suggestionList/.test(hot) && /vodRelayList/.test(hot), "第 3 步搜索接力仍在");
ok(/func grid\(/.test(hot) && /HotCard\(item: it, land: l\)/.test(hot), "热门网格与可点卡片仍在");
ok(/\.refreshable \{ await refresh\(force: true\) \}/.test(hot), "下拉刷新仍在");
ok(!/Timer\.publish/.test(hot), "没有常驻 Timer");

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
