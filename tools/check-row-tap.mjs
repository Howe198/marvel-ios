import fs from "node:fs";
import path from "node:path";

/* 第七批第 1 步自测：整行进详情、打卡只走最右圆圈。
 * 没有 Xcode，靠静态结构断言 + 计数（谁绑了 toggle、谁绑了 NavigationLink）。 */

let fails = 0;
const ok = (c, n) => { if (c) console.log("  ok   " + n); else { fails++; console.log("  FAIL " + n); } };
const src = fs.readFileSync(path.join(process.cwd(), "MarvelChecklist/ItemRowView.swift"), "utf8");
const list = fs.readFileSync(path.join(process.cwd(), "MarvelChecklist/ListDetailView.swift"), "utf8");
const topic = fs.readFileSync(path.join(process.cwd(), "MarvelChecklist/TopicDetailView.swift"), "utf8");
const ui = fs.readFileSync(path.join(process.cwd(), "MarvelChecklistUITests/ScreenshotTests.swift"), "utf8");

const count = (s, needle) => s.split(needle).length - 1;

console.log("ItemRowView 的点击分区");
ok(count(src, "toggle()") === 3 && count(src, "introOpen.toggle()") === 1,
   "toggle() 只有打卡 1 处调用 + 1 处定义（另 1 处是简介展开）");
ok(count(src, "NavigationLink {") === 1, "只有小行还走 NavigationLink（大行改按钮回调）");
ok(count(src, 'accessibilityIdentifier("item-detail-link")') === 3, "小行 1 + 大行标题行 / 信息行各 1（同一行多个热区，都进详情）");
ok(count(src, "openArea {") === 4, "大行热区都走 openArea（海报 / 标题 / 信息行 / chevron）");
ok(/var onOpen: \(\(\) -> Void\)\? = nil/.test(src), "大行进详情走 onOpen 回调（destination 挂在列表页）");

const btnIdx = src.indexOf('accessibilityIdentifier("item-check-circle")');
const cirIdx = src.indexOf("private var checkCircle");
ok(btnIdx > -1 && cirIdx > -1, "打卡圆圈仍在，且固定行尾");
ok(/\.frame\(minWidth: 44, minHeight: 44\)\s*\n\s*\.contentShape\(Rectangle\(\)\)/.test(src),
   "圆圈热区是 min 44×44（B 档批次 1：随字号只增不减，任何档位不小于 44）");
ok(!/\.frame\(width: 44, height: 44\)/.test(src), "圆圈热区不再写死 44×44（否则 AX3 下图标会被裁）");
ok(/Image\(systemName: "chevron\.right"\)/.test(src), "行内保留 chevron 作为「可点进详情」的视觉提示");
ok(/RowFrameKey\.self/.test(src), "烟花仍取行坐标（RowFrameKey 未丢）");

console.log("覆盖范围");
ok(/ItemRowView\(item: item, storageKey: list\.storageKey/.test(list), "清单详情用 ItemRowView");
ok(/large: largeRows, onOpen: open\)/.test(list), "大行由清单页传入 onOpen（统一 push）");
ok(/navigationDestination\(isPresented: detailPresented\)/.test(list), "详情 destination 挂在清单页，不挂在行上");
ok(/ListDetailView\(list: list(, largeRows: true)?\)/.test(topic), "专题详情复用 ListDetailView（同一行组件，第七批第 4 步只是传 largeRows）");
ok(/item-detail-link/.test(ui), "截图测试仍通过 item-detail-link 进详情");

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
