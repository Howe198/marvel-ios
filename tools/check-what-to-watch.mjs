/* 第七批第 8 步自测：今晚看什么（随机抽一部没看过的）。
 * 断言口径：只抽没看过的、片单优先、可重抽、抽中能进详情、绝不改片单/打卡数据。
 * 用法：node tools/check-what-to-watch.mjs
 */
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const mine = fs.readFileSync(path.join(root, "MarvelChecklist/MineView.swift"), "utf8");
const watch = fs.readFileSync(path.join(root, "MarvelChecklist/WatchlistStore.swift"), "utf8");

let pass = 0, fail = 0;
const ok = (cond, name) => {
  if (cond) { console.log("  ok   " + name); pass++; }
  else { console.log("  FAIL " + name); fail++; }
};

console.log("① 池子：只放没看过的");
ok(/private var tonightPool: \[TonightPick\]/.test(mine), "有抽签池");
ok(/watchlist\.entries\.filter \{\s*!progress\.isDone\(WatchlistStore\.storageKey, \$0\.id\)/.test(mine), "片单里只看没打卡的");
ok(/for it in list\.items where !progress\.isDone\(list\.storageKey, it\.id\)/.test(mine), "清单里也只看没打卡的");
ok(/if !undone\.isEmpty \{ return undone\.map \{ \.watch\(\$0\) \} \}/.test(mine), "片单优先");
ok(/seen\.insert\(MatchKey\.norm\(it\.title\)\)\.inserted/.test(mine), "跨清单按片名去重（同片只出现一次）");

console.log("② 抽与重抽");
ok(/private func rollTonight\(_ pool: \[TonightPick\]\)/.test(mine), "有 rollTonight");
ok(/for _ in 0\.\.<6 where next\?\.id == tonight\?\.id/.test(mine), "换一部时尽量不抽回同一部");
ok(/if pool\.count == 1 \{ tonight = pool\[0\]; return \}/.test(mine), "池里只有一部时直接用它（不死循环）");
ok(/accessibilityIdentifier\("tonight-roll"\)/.test(mine), "「抽一部」有稳定标识");
ok(/accessibilityIdentifier\("tonight-reroll"\)/.test(mine), "「换一部」有稳定标识");

console.log("③ 抽中能进详情（详情里就能播）");
ok(/NavigationLink \{\s*tonightDestination\(pick\)/.test(mine), "抽中行有进详情的入口");
ok(/case \.watch\(let e\):[\s\S]{0,400}HomeDetailView\(suggestion:/.test(mine), "片单条目按片单身份进详情");
ok(/case \.list\(let it, let key\):\s*HomeDetailView\(item: it, listKey: key\)/.test(mine), "清单条目带 listKey 进详情");
ok(/accessibilityIdentifier\("tonight-open"\)/.test(mine), "「看这部」有稳定标识");

console.log("④ 不碰数据：只抽与跳转");
const tonightBlock = mine.slice(mine.indexOf("// MARK: - 今晚看什么"), mine.indexOf("// MARK: - 点播源"));
ok(!/watchlist\.(remove|add|toggle)/.test(tonightBlock), "抽签不改片单（没有 add/remove/toggle）");
ok(!/progress\.toggle|progress\.setSeasons/.test(tonightBlock), "抽签不改打卡");
ok(!/UserDefaults|\.set\(|JSONEncoder/.test(tonightBlock), "抽签不写任何存储（只用片单/打卡的读接口）");

console.log("⑤ 入口与空态");
ok(/recentCard\n\s+tonightCard\n\s+vodCard/.test(mine), "入口在「我的」页：最近观看 → 今晚看什么 → 点播源");
ok(/没有没看过的片了/.test(mine), "池空时给明确空态");
ok(/从没看过的条目里随机抽一部，抽中了点进去就能播/.test(mine), "首屏写明规则");
ok(/struct Entry: Identifiable, Codable, Equatable/.test(watch), "用的还是片单既有条目类型（没有新数据形状）");

console.log("\n" + (fail === 0 ? "ALL PASS" : `${fail} FAILED`) + ` (${pass} passed)`);
process.exit(fail === 0 ? 0 : 1);