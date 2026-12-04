/* 第七批第 6 步自测：继续观看 / 最近观看 / 播放位置本地记录。
 * 只做静态断言（不能在本机编译 Swift）：要么断言「必须存在的实现口径」，
 * 要么断言「绝不能出现的越界」（写源站地址进本地记录、把位置写进存档、改打卡口径）。
 * 用法：node tools/check-continue-watching.mjs
 */
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const read = (p) => fs.readFileSync(path.join(root, p), "utf8");
const progress = read("MarvelChecklist/PlayProgress.swift");
const detail = read("MarvelChecklist/HomeDetailView.swift");
const vodTab = read("MarvelChecklist/VodTabView.swift");
const mine = read("MarvelChecklist/MineView.swift");
const playback = read("MarvelChecklist/VodPlayback.swift");
const archive = read("MarvelChecklist/Archive.swift");
const pbx = read("MarvelChecklist.xcodeproj/project.pbxproj");

let pass = 0, fail = 0;
const ok = (cond, name) => {
  if (cond) { console.log("  ok   " + name); pass++; }
  else { console.log("  FAIL " + name); fail++; }
};

console.log("① 本地记录：只存本机、不进存档、不存源地址");
ok(/static let storageKey = "native_play_marks_v1"/.test(progress), "新键声明为 native_play_marks_v1");
ok(!/native_play_marks_v1/.test(archive), "存档代码完全不认这个键（不进存档格式）");
ok(!/\burl\b|URL/.test(progress.replace(/\/\/.*$/gm, "").replace(/\/\*[\s\S]*?\*\//g, "")), "PlayMark 结构里没有 url 字段（不落地源站地址）");
ok(!/http:\/\/|https:\/\//.test(progress), "PlayProgress.swift 里没有任何 URL 字面量");
ok(/struct PlayMark: Codable, Identifiable/.test(progress), "PlayMark 可编码（只进本机 UserDefaults）");
ok(/JSONEncoder\(\)\.encode\(marks\)/.test(progress), "落盘走 JSON 存 UserDefaults");

console.log("② 记录口径：不猜、不打扰");
ok(/static let minPosition: Double = 20/.test(progress), "位置 < 20 秒不记（刚点开就退的不算在看）");
ok(/m.position \/ m.duration >= 0\.95/.test(progress), "≥95% 记 finished，只用于隐藏「继续」");
ok(/func latest\(key: String, itemId: String\) -> PlayMark\?/.test(progress), "按 (清单, 条目) 取最新记录");
ok(/marks\.filter \{ !\$0\.finished \}\.prefix\(limit\)/.test(progress), "最近观看只看没看完的");
ok(/static let maxCount = 20/.test(progress) && /prefix\(Self\.maxCount\)/.test(progress), "条数封顶 20，不会无限长大");
ok(/if duration > 1 \{/.test(progress), "时长未知时不编「还剩多少分钟」");
ok(/return "已看到 \\\(PlayMark\.clock\(position\)\)"/.test(progress), "时长未知退化成「已看到 12:34」");

console.log("③ 播放层：只报位置，不碰打卡");
ok(/var startAt: Double = 0/.test(playback), "PlayTarget 带续播起点 startAt");
ok(/onProgress: \(\(Double, Double\) -> Void\)\?/.test(playback), "播放页提供 onProgress(位置, 时长)");
ok(/abs\(position - lastSavedPosition\) >= 5/.test(playback), "每 5 秒才报一次（不每秒写盘）");
ok(/if lastPosition > 0 \{ onProgress\?\(lastPosition, lastDuration\) \}/.test(playback), "退出播放页补报最后一次位置");
ok(/firedNinety/.test(playback) && /secs \/ total >= 0\.9/.test(playback), "90% 弹确认的原有口径未改");
ok(!/ProgressStore|progress\.toggle/.test(playback), "播放层仍然不写任何人打卡（映射留在详情页）");

console.log("④ 详情页：继续第 N 集 · 还剩 X 分钟");
ok(/private var resumeMark: PlayMark\?/.test(detail), "详情页有 resumeMark");
ok(/playMarks\.latest\(key: ctx\.key, itemId: ctx\.id\)/.test(detail), "按 episodeContext 取记录（片单/清单两条路都覆盖）");
ok(/accessibilityIdentifier\("resume-play"\)/.test(detail), "「继续」行有稳定标识（截图/测试用）");
ok(/"继续观看" : "继续" \+ mark\.episodeText/.test(detail), "剧集显示「继续第 N 集」，电影显示「继续观看」");
ok(/mark\.remainText \+ " · 从上次位置接着播"/.test(detail), "副标题写明「还剩 X 分钟 · 从上次位置接着播」");
ok(/startAt: mark\.position/.test(detail), "续播把记下的位置传给播放页");
ok(/item\.lines\.firstIndex \{ \$0\.name == mark\.lineName \}/.test(detail), "优先同名线路，换源时按同序号降级");
ok(/playError = "这次没查到可播放的源/.test(detail), "查不到源时明说，不悄悄从头播");
ok(/onProgress: \{ pos, dur in recordProgress\(target, pos, dur\) \}/.test(detail), "播放位置接进详情页的记录函数");

console.log("⑤ 我的 → 最近观看");
ok(/recentCard/.test(mine) && /playMarks\.recent\(5\)/.test(mine), "「我的」页有最近观看（最多 5 条）");
ok(/HomeDetailView\(item: it, listKey: list\.storageKey\)/.test(mine), "清单条目可直接点回详情页");
ok(/HomeDetailView\(suggestion: DoubanClient\.Suggestion\(/.test(mine), "片单条目也能点回详情页");
ok(/已不在清单里/.test(mine), "条目被移除时明说，不给点不动的行");
ok(/打卡仍按 90% 弹确认，跟这里无关/.test(mine), "界面上写清与打卡无关");

console.log("⑥ 点播 tab 的边界 + 工程登记");
ok(/guard let e = linkEntry else \{ return \}/.test(vodTab), "点播 tab 只记已在片单里的片（没有打卡落点的不记）");
ok((pbx.match(/PlayProgress\.swift/g) || []).length === 6, "pbxproj 四处都登记了（6 次引用）");

console.log("\n" + (fail === 0 ? "ALL PASS" : `${fail} FAILED`) + ` (${pass} passed)`);
process.exit(fail === 0 ? 0 : 1);