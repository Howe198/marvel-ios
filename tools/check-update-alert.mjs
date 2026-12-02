/* 第七批第 7 步自测：片单剧集「有新集」红点。
 * 静态断言口径：只在打开 App 时查、第一次见只记基线、失败静默、只存本机、不进存档。
 * 用法：node tools/check-update-alert.mjs
 */
import fs from "node:fs";
import path from "node:path";

const root = path.resolve(import.meta.dirname, "..");
const read = (p) => fs.readFileSync(path.join(root, p), "utf8");
const alert = read("MarvelChecklist/UpdateAlert.swift");
const client = read("MarvelChecklist/VodClient.swift");
const watch = read("MarvelChecklist/WatchlistView.swift");
const app = read("MarvelChecklist/MarvelChecklistApp.swift");
const archive = read("MarvelChecklist/Archive.swift");
const pbx = read("MarvelChecklist.xcodeproj/project.pbxproj");

let pass = 0, fail = 0;
const ok = (cond, name) => {
  if (cond) { console.log("  ok   " + name); pass++; }
  else { console.log("  FAIL " + name); fail++; }
};

console.log("① 触发时机：只在打开 App 时查，不轮询");
ok(/await UpdateAlertStore\.shared\.check\(entries: WatchlistStore\.shared\.entries/.test(app), "RootView 打开 App 时调一次检查");
ok(/if ranThisLaunch \{ return \}/.test(alert), "每次启动最多跑一次");
ok(/static let cooldown: TimeInterval = 6 \* 3600/.test(alert), "6 小时内不重复打源站");
ok(!/Timer|DispatchSourceTimer|BGTask/.test(alert), "没有定时器 / 后台任务（不做轮询与推送）");

console.log("② 判据：只比集数，不猜");
ok(/var latestEpisode: Int/.test(client), "VodItem 提供「最新到第几集」");
ok(/if let r = remarksEpisode, r > n \{ n = r \}/.test(client), "线路集数与 vod_remarks 数字取大");
ok(/pattern: "\\\\d\{1,4\}"/.test(client), "remarks 只认连续数字，解析不出就是 nil");
ok(/remarks: str\(raw\["vod_remarks"\]\)/.test(client), "解析 vod_remarks 原文");
ok(/guard latest >= 2 else \{ continue \}/.test(alert), "集数 < 2 / 查不到 → 静默跳过");
ok(/if latest > old \{/.test(alert), "只有比上次多才挂提示（不会平白亮）");

console.log("③ 第一次见只记基线");
ok(/if let old = seen\[e\.id\] \{/.test(alert) && /seen\[e\.id\] = latest\n\s+seenChanged = true/.test(alert), "首次见到的剧集只记基线，不亮红点");

console.log("④ 只存本机、不进存档、不存源地址");
ok(/static let seenKey = "native_update_seen_v1"/.test(alert), "新键 native_update_seen_v1");
ok(/static let pendingKey = "native_update_pending_v1"/.test(alert), "新键 native_update_pending_v1（待提示）");
ok(/static let checkKey = "native_update_check_v1"/.test(alert), "新键 native_update_check_v1（上次检查时间）");
ok(!/native_update_/.test(archive), "存档代码不认这几个键");
ok(!/http:\/\/|https:\/\//.test(alert), "UpdateAlert.swift 无 URL 字面量（不上报、不外链）");
ok(/static let maxPerRun = 12/.test(alert), "每次最多查 12 部（片单长也不卡启动）");

console.log("⑤ 界面：片单行红点 + 点掉即已读");
ok(/update: updates\.hit\(for: row\.entry\.id\)\?\.latest/.test(watch), "片单行读本机提示");
ok(/Text\("更新到第 \\\(up\) 集"\)/.test(watch), "行内显示「更新到第 X 集」");
ok(/updates\.acknowledge\(row\.entry\.id\)/.test(watch), "点掉即 acknowledge（记成已读）");
ok(/Text\("\\\(updates\.pending\.count\) 部有更新"\)/.test(watch), "表头汇总「N 部有更新」");
ok(/if !entries\.isEmpty|recentCard|emptyState/.test(watch), "片单页原有结构与空态未被破坏");

console.log("⑥ 工程登记");
ok((pbx.match(/UpdateAlert\.swift/g) || []).length === 6, "pbxproj 四处都登记了（6 次引用）");

console.log("\n" + (fail === 0 ? "ALL PASS" : `${fail} FAILED`) + ` (${pass} passed)`);
process.exit(fail === 0 ? 0 : 1);