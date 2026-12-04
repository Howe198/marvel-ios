/* 「我的」页口径对照：把 Swift 的 summarize / streak / monthly 用 Node 复刻，
 * 与小程序 utils/stats.js 跑同一份数据比数字。
 *
 * 守的几条（都是清单里明确要求的）：
 *   · 统计按 id 去重 —— endgame 与 beginner 重叠 40 部，直接相加会得出假数字
 *   · 连续打卡「今天没看也不清零，从昨天往回数」
 *   · 徽章判据与 stats.js 的 evalBadges 一致（抽查 2 个）
 *
 * 用法：node tools/check-mine-math.mjs --mp <小程序工程目录>
 */
import fs from 'node:fs';
import path from 'node:path';
import { createRequire } from 'node:module';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const argIdx = process.argv.indexOf('--mp');
const MP = argIdx > 0
  ? path.resolve(process.argv[argIdx + 1])
  : path.resolve(ROOT, '..', 'marvel-checklist', 'marvel-checklist-miniprogram');

const data = JSON.parse(fs.readFileSync(path.join(ROOT, 'AppData', 'native-data.json'), 'utf8'));
const say = (...a) => console.log(a.join(' '));
let bad = 0;
const check = (name, ok, extra) => { say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : '')); if (!ok) bad++; };

/* ---------- Swift 侧复刻 ---------- */
function swiftSummarize(done) {
  const byId = new Map();
  data.lists.forEach((l) => {
    const map = done[l.storageKey] || {};
    l.items.forEach((it) => {
      const cur = byId.get(it.id) || { min: null, series: false, done: false, epsDone: 0, epsTotal: 0 };
      if (cur.min == null && typeof it.min === 'number') cur.min = it.min;
      if ((it.type || '').includes('剧集')) {
        cur.series = true;
        const total = (it.seasonList || []).reduce((a, s) => a + (s.eps || 0), 0);
        if (total > cur.epsTotal) cur.epsTotal = total;
      }
      if (map[it.id] != null) cur.done = true;
      byId.set(it.id, cur);
    });
  });
  let doneN = 0, minutes = 0, watching = 0;
  byId.forEach((r) => {
    if (r.done) { doneN++; minutes += r.min || 0; }
    if (r.series && r.epsTotal > 0 && r.epsDone > 0 && r.epsDone < r.epsTotal) watching++;
  });
  return { films: byId.size, done: doneN, minutes, watching, lists: data.lists.filter((l) => l.items.length).length };
}
function dayKey(ts) {
  const d = new Date(ts);
  return d.getFullYear() + '-' + (d.getMonth() + 1) + '-' + d.getDate();
}
function swiftStreak(done, now) {
  const days = new Set();
  Object.values(done).forEach((m) => Object.values(m).forEach((ts) => { if (ts > 0) days.add(dayKey(ts)); }));
  if (!days.size) return 0;
  const cur = new Date(now); cur.setHours(0, 0, 0, 0);
  if (!days.has(dayKey(cur.getTime()))) cur.setDate(cur.getDate() - 1);
  let n = 0;
  while (days.has(dayKey(cur.getTime()))) { n++; cur.setDate(cur.getDate() - 1); }
  return n;
}
function swiftBadges(list, done, streak) {
  const map = done[list.storageKey] || {};
  const rows = list.items;
  const doneN = rows.filter((r) => map[r.id] != null).length;
  const allDone = rows.length > 0 && doneN === rows.length;
  const must = rows.filter((r) => r.tier === 'must');
  const opt = rows.filter((r) => r.tier === 'opt');
  const high = rows.filter((r) => parseFloat(r.d) >= 8.5);
  return (list.badges || []).map((b) => {
    let got = false;
    switch (b.kind) {
      case 'streak7': got = streak >= 7; break;
      case 'all': got = allDone; break;
      case 'must': got = must.length > 0 && must.every((r) => map[r.id] != null); break;
      case 'opt': got = opt.length > 0 && opt.every((r) => map[r.id] != null); break;
      case 'done': got = doneN >= (b.need || 10); break;
      case 'high': got = high.length > 0 && high.every((r) => map[r.id] != null); break;
      default: got = false;
    }
    return { name: b.n, got };
  });
}

/* ---------- 小程序侧（真源码） ---------- */
globalThis.wx = { getStorageSync() { return null; }, setStorageSync() {}, removeStorageSync() {}, getSystemInfoSync() { return {}; } };
const require_ = createRequire(path.join(MP, 'utils', 'x.js'));
const Stats = require_('./stats.js');
const miniLists = require_('./lists.js');

const NL = String.fromCharCode(10);
function scenario(name, build, now) {
  const store = build();
  globalThis.wx.getStorageSync = (k) => store[k] || null;
  // 小程序 groups()：按它自己的 itemsOf 取条目 + 存档
  const Archive = require_('./archive.js');
  const groups = Archive.groups();
  const mini = Stats.summarizeAll(groups);
  const miniStreak = Stats.calcStreakAll(groups);

  const doneByKey = {};
  Object.keys(store).forEach((k) => { doneByKey[k] = store[k].done; });
  const swift = swiftSummarize(doneByKey);
  const swStreak = swiftStreak(doneByKey, now || Date.now());

  say('');
  say('场景：' + name);
  check('影片数（去重）', swift.films === mini.films, swift.films + ' vs ' + mini.films);
  check('看完数', swift.done === mini.done, swift.done + ' vs ' + mini.done);
  check('看片时长（估算）', swift.minutes === mini.minutes, swift.minutes + ' vs ' + mini.minutes);
  check('片单数', swift.lists === mini.lists, swift.lists + ' vs ' + mini.lists);
  check('连续打卡', swStreak === miniStreak, swStreak + ' vs ' + miniStreak);
  return { store, doneByKey, streak: swStreak, groups };
}

function mkDone(pick, baseTs) {
  const store = {};
  data.lists.forEach((l) => {
    const chosen = l.items.filter((_, i) => pick(l.key, i, l));
    if (!chosen.length) return;
    store[l.storageKey] = { done: Object.fromEntries(chosen.map((x, i) => [x.id, baseTs + i * 1000])) };
  });
  return store;
}

// 用「今天」而不是写死日期：小程序 stats.js 的连续打卡按真实当前日算，
// 固定成某一天会让这个测试在第二天自动变红（2026-12-04 修）。
const NOW = Date.now();
const todayStart = new Date();
todayStart.setHours(0, 0, 0, 0);
const TODAY = todayStart.getTime();

const s1 = scenario('全空', () => ({}), NOW);
const s2 = scenario('每份清单勾一半', () => mkDone((k, i) => i % 2 === 0, TODAY), NOW);
const s3 = scenario('全勾', () => mkDone(() => true, TODAY), NOW);
// 连续打卡：今天 + 昨天 + 前天 → 3；只有前天 → 0（今天没看、昨天也没看）
const s4 = scenario('连续 3 天', () => ({
  mcu_endgame_v1: { done: {
    [data.lists.find((l) => l.key === 'endgame').items[0].id]: TODAY,
    [data.lists.find((l) => l.key === 'endgame').items[1].id]: TODAY - 86400000,
    [data.lists.find((l) => l.key === 'endgame').items[2].id]: TODAY - 2 * 86400000,
  } },
}), NOW);
const s5 = scenario('只有前天（今天/昨天都没看）', () => ({
  mcu_endgame_v1: { done: { [data.lists.find((l) => l.key === 'endgame').items[0].id]: TODAY - 2 * 86400000 } },
}), NOW);

/* ---------- 徽章抽查 2 个 ---------- */
say('');
say('徽章抽查（与 stats.js evalBadges 比）');
const endgame = data.lists.find((l) => l.key === 'endgame');
const swList = data.lists.find((l) => l.key === 'swOrder');

// 场景 A：endgame 全部必看勾完 → 「主线通关」(must) 应点亮
const doneAllMust = {};
endgame.items.filter((x) => x.tier === 'must').forEach((x) => { doneAllMust[x.id] = TODAY; });
const storeA = { mcu_endgame_v1: { done: doneAllMust, sting: {}, eps: {}, seasons: {} } };
globalThis.wx.getStorageSync = (k) => storeA[k] || null;
const miniA = Stats.evalBadges(miniLists.LISTS.endgame.badges, miniLists.itemsOf('endgame'),
  { done: doneAllMust }, Stats.calcStreak(doneAllMust));
const swA = swiftBadges(endgame, { mcu_endgame_v1: doneAllMust }, 0);
const mA = miniA.find((b) => b.n === '主线通关');
const sA = swA.find((b) => b.name === '主线通关');
check('「主线通关」(must) 在必看全勾时点亮', !!mA.got && sA.got, '小程序 ' + mA.got + ' / Swift ' + sA.got);
// 「多元宇宙学者」(all) 这时候不该点亮
const mB = miniA.find((b) => b.n === '多元宇宙学者');
const sB = swA.find((b) => b.name === '多元宇宙学者');
check('「多元宇宙学者」(all) 未全勾时不点亮', !mB.got && !sB.got, '小程序 ' + mB.got + ' / Swift ' + sB.got);

// 场景 B：星战全勾 → 「天行者传奇」(must) 与「银河漫游者」(all) 都点亮
const storeB = { sw_order_v1: { done: Object.fromEntries(swList.items.map((x) => [x.id, TODAY])), sting: {}, eps: {}, seasons: {} } };
globalThis.wx.getStorageSync = (k) => storeB[k] || null;
const miniB = Stats.evalBadges(miniLists.LISTS.swOrder.badges, miniLists.itemsOf('swOrder'),
  { done: Object.fromEntries(swList.items.map((x) => [x.id, TODAY])) }, 1);
const swB = swiftBadges(swList, { sw_order_v1: Object.fromEntries(swList.items.map((x) => [x.id, TODAY])) }, 1);
['天行者传奇', '银河漫游者'].forEach((nm) => {
  const a = miniB.find((b) => b.n === nm);
  const b = swB.find((x) => x.name === nm);
  check('星战全勾 →「' + nm + '」点亮', !!a.got && b.got, '小程序 ' + a.got + ' / Swift ' + b.got);
});

say('');
say(bad ? '✗ 有 ' + bad + ' 项不一致' : '✓ 我的页口径与小程序一致');
process.exit(bad ? 1 : 0);
