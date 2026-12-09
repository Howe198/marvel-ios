import fs from "node:fs";
import path from "node:path";

/* 第七批第 5 步自测：专题装修（主题头图 + 旗舰倒计时）。
 * 这步的风险不在布局，在「别编」：假图、外链、假日期三条红线。
 * 所以断言主要盯来源，其次盯版式顺序。 */

let fails = 0;
const ok = (c, n) => { if (c) console.log("  ok   " + n); else { fails++; console.log("  FAIL " + n); } };
const root = process.cwd();
const read = (f) => fs.readFileSync(path.join(root, f), "utf8");
const theme = read("MarvelChecklist/TopicTheme.swift");
const detail = read("MarvelChecklist/TopicDetailView.swift");
const topics = read("MarvelChecklist/TopicsView.swift");
const proj = read("MarvelChecklist.xcodeproj/project.pbxproj");

console.log("① 来源：不编图、不乱外链");
ok(/PosterCache\.shared\.image\(fallbackPath\)/.test(theme), "库内海报是兜底来源之一");
ok(/DoubanClient\.shared\.suggest\(flag\.query\)/.test(theme), "豆瓣封面走现有 DoubanClient.suggest（不新开接口）");
const literals = [...theme.matchAll(/https?:\/\/[^\s"']+/g)].map(m => m[0]);
ok(literals.length === 1 && literals[0] === "https://movie.douban.com/", `源码里只有豆瓣 Referer 一个 URL 字面量（实际 ${JSON.stringify(literals)}）`);
ok(!/\.(jpg|png)"/.test(theme), "没有写死任何图片文件名");
ok(/image_gen|generated|placeholder\.com|picsum/i.test(theme) === false, "没有生成图/占位图服务的痕迹");

console.log("② 来源：不编日期");
ok(/guard topicKey == "marvel" else \{ return nil \}/.test(theme), "只有漫威配了旗舰（其余不做倒计时）");
ok(/MarvelCountdown\.title/.test(theme) && /MarvelCountdown\.remaining\(now: ctx\.date\)/.test(detail), "倒计时复用 MarvelCountdown，与首页同一份");
ok(/if TopicTheme\.flagship\(topic\.key\) != nil/.test(detail), "非旗舰专题不渲染倒计时块");
const themeCode = theme.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
ok(!/20\d\d-\d\d-\d\d/.test(themeCode), "Theme 代码里没有另写一份日期字面量（注释里写来源不算）");
ok(/2026-12-16 00:00/.test(theme), "注释写明了日期来源（utils/lists.js RELEASE）");

console.log("③ 版式顺序：头图 → 标题/倒计时 → 影片");
const heroIdx = detail.indexOf("hero\n");
const cdIdx = detail.indexOf("countdownBlock");
const rowsIdx = detail.indexOf("EntryCard(row: row)");
ok(heroIdx > 0 && cdIdx > heroIdx && rowsIdx > cdIdx, "代码顺序 头图 → 倒计时 → 入口卡");
ok(/LinearGradient\(colors: \[\.clear, heroTint\.opacity\(0\.55\), Theme\.bg\]/.test(detail), "头图底部渐变融进背景（色调取头图主色）");
ok(/onTint: \{ heroTint = \$0 \}/.test(detail), "页面渐变跟着头图主色走");
/* 批次 6 起字号走 scaledFont(24, weight: .bold)：档位跟随系统，默认档视觉不变 */
ok(/Text\(topic\.title\)[\s\S]{0,80}scaledFont\(24, weight: \.bold\)/.test(detail), "标题压在图上（24pt 粗体，批次 6 走 scaledFont）");
ok(/height: 250/.test(detail), "通栏高 250");

console.log("④ 列表页：不再是纯 emoji 卡");
ok(/frame\(width: 52, height: 78\)/.test(topics), "卡片换成 52×78 海报缩略图");
ok(/poster: posterOf\(topic\)/.test(topics), "专题卡取第一个子清单的第一张海报");
ok(/poster: list\.items\.first\?\.cover \?\? ""/.test(topics), "清单卡同样用真实海报");
ok(/Text\(card\.icon\)/.test(topics), "读不到海报才退回 emoji");

console.log("⑤ 工程登记 & 不影响进度");
const entries = (proj.match(/TopicTheme/gi) || []).length;
ok(entries >= 4, `pbxproj 四处都登记了（实际 ${entries} 处）`);
ok(/accessibilityIdentifier\("topic-entry-\\\(idx\)"\)/.test(detail), "入口卡标识还在（06b 截图依赖）");
ok(!/ListDetailView\(list: list\)\n/.test(detail), "入口仍传 largeRows（第 4 步的尺寸没被这步覆盖）");
ok(/largeRows: true/.test(detail), "largeRows: true 仍在");

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
