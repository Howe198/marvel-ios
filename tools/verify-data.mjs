/* 校验 AppData/native-data.json —— CI 的「校验输入数据」那一步就是跑它。
 *
 * 为什么单独成文件：校验口径会随模块增加而变（2026-12-01 加了专题），
 * 写在 workflow 的 shell 里每改一次都要动 .github/workflows/，而那个目录
 * 需要 workflow 权限才能推。抽成脚本后口径跟着代码走，workflow 只调一行。
 *
 * 用法：node tools/verify-data.mjs
 * 退出码：0 = 通过；1 = 数据不完整，构建应当中止。
 * 失败时把**具体哪一项不达标**打出来，不要只说「校验失败」。
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DATA = path.join(ROOT, 'AppData', 'native-data.json');
const IMG = path.join(ROOT, 'AppData', 'img');

let failed = false;
const fail = (msg) => { console.error('✗ ' + msg); failed = true; };
const ok = (msg) => console.log('✓ ' + msg);

if (!fs.existsSync(DATA)) {
  console.error('找不到 AppData/native-data.json，先跑 node tools/export-data.mjs');
  process.exit(1);
}
const d = JSON.parse(fs.readFileSync(DATA, 'utf8'));

/* ---------- 清单（2026-11 首版就在守的几条） ---------- */
const n = Number(d.itemCount);
const countItems = (d.lists || []).reduce((a, l) => a + (l.items || []).length, 0);
console.log('条目数 ' + n + '（lists 里实际 ' + countItems + '）');
if (!(n >= 300)) fail('条目少于 300，数据导出不完整');
if (n !== countItems) fail('itemCount 与 lists[].items 实际条数不一致：' + n + ' vs ' + countItems);

const listCount = (d.lists || []).length;
if (listCount !== 8) fail('清单数应为 8，实际 ' + listCount);

/* 每条清单的 count 必须与 items.length 对上（导出脚本里两个值分开算过） */
(d.lists || []).forEach((l) => {
  if (l.count !== (l.items || []).length) fail('清单 ' + l.key + ' 的 count 与 items 长度不一致');
});

/* 条目 id 在**清单内**唯一。跨清单重复是设计如此：endgame 与 beginner 共用 40 部漫威
 * （同一批 DATA 条目），打卡状态按 storageKey 各存一份 —— 这是小程序的行为，
 * 不是数据错误。专题与清单靠 id 对齐，靠的正是「同一 id 就是同一部片」。
 * 真正要守的是：同一份清单里没有重复 id（重了会一勾勾两条）。 */
const ids = new Set();
let dup = 0;
(d.lists || []).forEach((l) => {
  const seen = new Set();
  (l.items || []).forEach((it) => {
    if (!it.id) fail('清单 ' + l.key + ' 有空 id 的条目');
    if (seen.has(it.id)) dup++; else seen.add(it.id);
    ids.add(it.id);
  });
});
if (dup) fail('同一清单内条目 id 重复 ' + dup + ' 个');
ok('条目 id 清单内唯一，跨清单去重后 ' + ids.size + ' 个');

/* ---------- 封面（文件夹整体拷进 Bundle，缺图界面会出空块） ---------- */
const jpg = fs.existsSync(IMG) ? fs.readdirSync(IMG).filter((f) => f.toLowerCase().endsWith('.jpg')).length : 0;
console.log('封面 ' + jpg + ' 张');
if (!(jpg >= 300)) fail('封面少于 300 张');

/* ---------- 专题（2026-12-01 第 0 步新增的口径） ----------
 * 守三件事：
 *   ① 五个专题都在、顺序与 TOPIC_ORDER 一致（少一个 = 专题 tab 少一张卡，装上才发现）
 *   ② 每个专题的 itemIds 都能在清单里找到同 id 的条目（找不到就是「专题里点不开」）
 *   ③ 专题条目数不少于它自己写的子清单条目数（配置与数据脱节会在这里露出来）
 */
const topics = d.topics || [];
const TOPIC_KEYS = ['marvel', 'sw', 'annual', 'emmy', 'appletv'];
if (topics.length !== TOPIC_KEYS.length) {
  fail('专题数应为 ' + TOPIC_KEYS.length + '，实际 ' + topics.length);
}
const gotKeys = topics.map((t) => t.key).join(',');
if (gotKeys !== TOPIC_KEYS.join(',')) fail('专题顺序应为 ' + TOPIC_KEYS.join(',') + '，实际 ' + gotKeys);

let orphan = 0;
let badEntry = 0;
topics.forEach((t) => {
  if (!t.navTitle) fail('专题 ' + t.key + ' 缺 navTitle');
  if (!t.itemIds || !t.itemIds.length) fail('专题 ' + t.key + ' 没有条目');
  if (t.itemCount !== (t.itemIds || []).length) fail('专题 ' + t.key + ' 的 itemCount 与 itemIds 长度不一致');
  if (!t.entries || !t.entries.length) fail('专题 ' + t.key + ' 没有子清单入口');
  (t.itemIds || []).forEach((id) => { if (!ids.has(id)) orphan++; });
  (t.entries || []).forEach((e) => {
    if (!e.list) badEntry++;
    if (!e.storageKey) badEntry++;
  });
  const maxChild = Math.max(0, ...(t.entries || []).map((e) => e.count || 0));
  if (t.itemCount < maxChild) fail('专题 ' + t.key + ' 只有 ' + t.itemCount + ' 条，少于子清单的 ' + maxChild + ' 条');
});
if (orphan) fail('专题引用了 ' + orphan + ' 个清单里不存在的条目 id（打卡状态会接不上）');
if (badEntry) fail('专题子清单入口缺 list / storageKey：' + badEntry + ' 处');

const topicUnion = new Set();
topics.forEach((t) => (t.itemIds || []).forEach((id) => topicUnion.add(id)));
console.log('专题 ' + topics.length + ' 个 / 去重条目 ' + topicUnion.size + ' 条');
if (!(topicUnion.size >= 250)) fail('专题去重条目少于 250，专题数据不完整');
if (d.topicCount !== topics.length) fail('topicCount 与 topics 实际数量不一致');
if (d.topicItemCount !== topicUnion.size) fail('topicItemCount 与专题去重条目数不一致');

/* ---------- 旧壳不许回来 ---------- */
if (fs.existsSync(path.join(ROOT, 'www', 'index.html'))) {
  fail('检测到 www/index.html：这一版不再加载网页，资源结构被改回去了');
}

if (failed) {
  console.error('\n数据校验未通过，构建应当中止。');
  process.exit(1);
}
ok('输入检查通过');
