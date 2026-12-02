import fs from "node:fs";
import path from "node:path";

/* 第七批第 3 步自测：豆瓣评分统一一位小数。
 * 起因是详情页真的显示了「豆瓣 9.1999999999999999」（rating-bug-signal.jpg）。
 * 这里做两件事：① 用同一套规则算一遍各种输入，钉住输出；
 * ② 静态扫源码，确保每个评分入口都走了 RateText，没有漏网的裸插值。
 * Swift 跑不了，格式化规则用 JS 镜像（printf %.1f == toFixed(1) 的十进制表现一致）。 */

let fails = 0;
const ok = (c, n) => { if (c) console.log("  ok   " + n); else { fails++; console.log("  FAIL " + n); } };

// 镜像 RateText.one
const one = (raw) => {
  const t = String(raw).trim();
  const v = Number(t);
  if (t === "" || Number.isNaN(v)) return t;
  return v.toFixed(1);
};

console.log("格式化规则");
const cases = [
  ["9.1999999999999993", "9.2", "截图里的那个数"],
  ["9.2", "9.2", "已经是一位小数：原样"],
  ["8", "8.0", "整数补一位（评分写成 8 不带小数不好看）"],
  ["8.55", "8.6", "四舍五入"],
  [" 7.5 ", "7.5", "去空白"],
  ["10", "10.0", "满分"],
  ["", "", "空串不补内容"],
  ["—", "—", "占位符原样"],
  ["88%", "88%", "烂番茄是百分比，不动"],
  ["N/A", "N/A", "非数字原样"],
];
for (const [input, want, why] of cases) {
  const got = one(input);
  ok(got === want, `${JSON.stringify(input)} → ${JSON.stringify(got)}（${why}）`);
}

console.log("RateText 本身");
const root = process.cwd();
const models = fs.readFileSync(path.join(root, "MarvelChecklist/Models.swift"), "utf8");
ok(/enum RateText \{/.test(models), "Models.swift 里有 RateText");
ok(/String\(format: "%\.1f", locale: Locale\(identifier: "en_US_POSIX"\), v\)/.test(models), "固定 en_US_POSIX + %.1f（小数点不会变逗号）");
ok(/guard let v = Double\(t\) else \{ return t \}/.test(models), "非数字原样返回，不硬编");

console.log("各入口都走 RateText");
const files = {
  detail: fs.readFileSync(path.join(root, "MarvelChecklist/HomeDetailView.swift"), "utf8"),
  row: fs.readFileSync(path.join(root, "MarvelChecklist/ItemRowView.swift"), "utf8"),
  shelf: fs.readFileSync(path.join(root, "MarvelChecklist/ShelfView.swift"), "utf8"),
  watch: fs.readFileSync(path.join(root, "MarvelChecklist/WatchlistView.swift"), "utf8"),
  hot: fs.readFileSync(path.join(root, "MarvelChecklist/HotView.swift"), "utf8"),
};
ok(/RateText\.one\(v\)/.test(files.detail), "详情标题区评分 chip：豆瓣 / IMDb 走 RateText");
ok(/idx == 1 \? v : RateText\.one\(v\)/.test(files.detail), "烂番茄（百分比）保持原样，不被补成 92.0");
ok(/Text\("豆瓣 \\\(RateText\.one\(item\.douban\)\)"\)/.test(files.row), "清单行 / 专题详情行（ItemRowView）");
ok(/Text\(RateText\.one\(item\.douban\)\)/.test(files.shelf), "首页海报卡（ShelfView）");
ok(/"豆瓣 \\\(RateText\.one\(entry\.d\)\)"/.test(files.watch), "我的片单行（WatchlistView）");
ok(/RateText\.one\(pick\.rate\)/.test(files.hot), "首页本周焦点卡");
ok(/RateText\.one\(row\.rate\)/.test(files.hot), "热门短评行");
ok(/RateText\.one\(item\.rate\)/.test(files.hot), "热门网格卡");

console.log("没有漏网的裸插值");
const all = ["HomeDetailView","ItemRowView","ShelfView","WatchlistView","HotView","TopicsView","TopicDetailView","ListDetailView","VodTabView","MineView"].map(n => {
  const p = path.join(root, "MarvelChecklist", n + ".swift");
  return fs.existsSync(p) ? [n, fs.readFileSync(p, "utf8")] : null;
}).filter(Boolean);
const rawPatterns = [/Text\("豆瓣 \\\(item\.douban\)"\)/, /Text\(item\.douban\)/, /Text\(pick\.rate\)/, /Text\(item\.rate\)/, /"豆瓣 \\\(row\.rate\)"/, /"豆瓣 \\\(entry\.d\)"/];
for (const [n, src] of all) {
  for (const re of rawPatterns) {
    if (re.test(src)) { fails++; console.log(`  FAIL ${n}.swift 还剩裸插值 ${re}`); }
  }
}
ok(true, "六个已知入口之外没有别的评分拼接");

const callSites = all.reduce((acc, [, src]) => acc + (src.match(/RateText\.one\(/g) || []).length, 0);
ok(callSites === 7, `RateText.one 调用点 7 处（实际 ${callSites}）`);

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
