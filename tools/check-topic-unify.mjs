import fs from "node:fs";
import path from "node:path";

/* 第七批第 4 步自测：专题 tab 不分清单 + 专题内行放大统一 + 长标题 2 行。
 * Swift 跑不了，这里做两件事：
 * ① 把「大行」的几何算一遍（2:3、跟首页网格卡对齐、比原尺寸大多少）；
 * ② 静态扫源码，钉住「只影响专题、清单 tab 与我的片单不变」这条边界。 */

let fails = 0;
const ok = (c, n) => { if (c) console.log("  ok   " + n); else { fails++; console.log("  FAIL " + n); } };
const root = process.cwd();
const read = (f) => fs.readFileSync(path.join(root, "MarvelChecklist", f), "utf8");
const topics = read("TopicsView.swift");
const itemRow = read("ItemRowView.swift");
const listDetail = read("ListDetailView.swift");
const topicDetail = read("TopicDetailView.swift");
const shelf = read("ShelfView.swift");
const watch = read("WatchlistView.swift");

console.log("① 大行几何");
const PW = 112, PH = 168, OW = 42, OH = 60;
ok(Math.abs(PW / PH - 2 / 3) < 0.005, `112×168 是 2:3（实际 ${(PW / PH).toFixed(4)}）`);
// 推荐页 3 列：390pt 宽、左右各 16、列间距 8×2
const homeW = (390 - 32 - 16) / 3;
const homeH = homeW * 1.5;
ok(Math.abs(homeW - PW) <= 4 && Math.abs(homeH - PH) <= 4,
   `与首页 3 列网格卡对齐（首页 ${homeW.toFixed(0)}×${homeH.toFixed(0)}，专题 ${PW}×${PH}）`);
ok((PW * PH) / (OW * OH) > 5, `面积是原来的 ${((PW * PH) / (OW * OH)).toFixed(1)} 倍`);
ok(PH / OH > 2.5, `高度是原来的 ${(PH / OH).toFixed(1)} 倍（42×60 → 112×168）`);

console.log("② 专题 tab 不再分清单");
ok(!/Text\("全部清单"\)/.test(topics), "去掉了「全部清单」分区标题");
ok(!topics.includes("struct ListCard"), "删掉了单独那套清单卡");
ok((topics.match(/struct CatalogCard/g) || []).length === 1, "只剩一种卡片 CatalogCard");
ok(/ForEach\(cards\)/.test(topics), "专题与清单走同一个 ForEach(cards)");
const topicPush = /for topic in store\.topics/.test(topics) && /out\.append\(Catalog/.test(topics);
const listPush = /for list in store\.lists/.test(topics) && (topics.match(/out\.append\(Catalog/g) || []).length === 2;
ok(topicPush && listPush, "两类都装进同一个 Catalog 数组（专题在前、清单在后）");
ok(!/Text\("全部清单"\)/.test(topics), "没有残留分区标题文本");

console.log("③ 大行只作用于专题");
ok(/var largeRows: Bool = false/.test(listDetail), "ListDetailView 默认 largeRows = false");
ok(/ItemRowView\(item: item, storageKey: list\.storageKey, showsTierLabel: true,\s*\n?\s*large: largeRows, onOpen: open\)/.test(listDetail), "行尺寸由调用方决定");
ok(/ListDetailView\(list: list, largeRows: true\)/.test(topics), "单子清单专题 → 大行");
ok(/ListDetailView\(list: list, largeRows: true\)/.test(topicDetail), "专题二级页 → 大行");
ok(!/largeRows: true/.test(shelf) && !/largeRows: true/.test(watch), "清单 tab / 我的片单没有开大行");

console.log("④ 行本身");
ok(/var large: Bool = false/.test(itemRow), "ItemRowView 默认 compact");
/* B 档批次 1 起这几个常量由 @ScaledMetric 派生，默认档位算出来仍是原值；
 * 断言改成「比例仍在、且夹了下限」，而不是旧的写死形式。 */
ok(/posterW: CGFloat \{ sized\(max\(42, basePosterW\), ratio: CGFloat\(112\) \/ 42\) \}/.test(itemRow), "海报宽 112 / 42（比例表达）");
ok(/posterH: CGFloat \{ sized\(max\(60, basePosterH\), ratio: CGFloat\(168\) \/ 60\) \}/.test(itemRow), "海报高 168 / 60（比例表达）");
ok(/titleSize: CGFloat \{ sized\(max\(14, baseTitleSize\), ratio: CGFloat\(17\) \/ 14\) \}/.test(itemRow), "标题 17 / 14（比例表达）");
ok(/metaSize: CGFloat \{ sized\(max\(11, baseMetaSize\), ratio: CGFloat\(12\) \/ 11\) \}/.test(itemRow), "信息行 12 / 11（比例表达）");
ok(/lineLimit\(2\)/.test(itemRow), "标题最多 2 行");
ok(/fixedSize\(horizontal: false, vertical: true\)/.test(itemRow), "2 行都排得下，不截断");
ok(/frame\(minWidth: 44, minHeight: 44\)/.test(itemRow), "打卡热区 min 44×44（只增不减，任何档位不小于 44）");
ok(/item-check-circle/.test(itemRow) && /item-detail-link/.test(itemRow), "两个标识都还在（截图测试依赖）");

console.log("⑤ 截图测试能拍到专题行");
const testFile = fs.readFileSync(path.join(root, "MarvelChecklistUITests/ScreenshotTests.swift"), "utf8");
ok(topicDetail.includes("topic-entry-\\(idx)"), "入口卡带 topic-entry-N 标识");
ok(/06b-topic-list/.test(testFile), "截图测试新增 06b-topic-list");

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
