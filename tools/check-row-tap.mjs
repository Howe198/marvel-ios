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
ok(count(src, "toggle()") === 2, "toggle() 只有 1 处调用 + 1 处定义（实际 " + count(src, "toggle()") + "）");
ok(count(src, "Button {") === 1, "行内只剩 1 个 Button（打卡圆圈）");
ok(count(src, "NavigationLink {") === 1, "行内只有 1 个 NavigationLink（整行）");

const navIdx = src.indexOf("NavigationLink {");
const btnIdx = src.indexOf("Button {");
ok(navIdx > -1 && btnIdx > navIdx, "NavigationLink 在前、打卡 Button 在后（圆圈固定在行最右）");
ok(/NavigationLink \{\s*\n\s*HomeDetailView\(item: item, listKey: storageKey\)/.test(src), "整行 NavigationLink 进 HomeDetailView（同一份详情）");
ok(/\.accessibilityIdentifier\("item-detail-link"\)/.test(src), "详情链接保留 item-detail-link（截图测试还在点它）");
ok(/\.accessibilityIdentifier\("item-check-circle"\)/.test(src), "圆圈有 item-check-circle 标识");
ok(/\.frame\(width: 44, height: 44\)\s*\n\s*\.contentShape\(Rectangle\(\)\)/.test(src), "圆圈热区 44×44，没缩小");
ok(/Image\(systemName: "chevron\.right"\)/.test(src), "行内保留 chevron 作为「可点进详情」的视觉提示");
ok(/RowFrameKey\.self/.test(src), "烟花仍取行坐标（RowFrameKey 未丢）");

console.log("覆盖范围");
ok(/ItemRowView\(item: item, storageKey: list\.storageKey/.test(list), "清单详情用 ItemRowView");
ok(/ListDetailView\(list: list(, largeRows: true)?\)/.test(topic), "专题详情复用 ListDetailView（同一行组件，第七批第 4 步只是传 largeRows）");
ok(/item-detail-link/.test(ui), "截图测试仍通过 item-detail-link 进详情");

console.log(fails === 0 ? "\nALL PASS" : "\n" + fails + " FAILED");
process.exit(fails === 0 ? 0 : 1);
