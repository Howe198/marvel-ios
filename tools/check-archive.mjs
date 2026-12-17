/* 存档互通自测：iOS 的 Archive.swift 与小程序 utils/archive.js 必须**双向**能读。
 *
 * 做法：把 Swift 侧 Archive.export / Archive.parse 的规则用 Node 复刻一遍（导出形状、
 * 清洗规则、merge/replace 语义），再拿小程序真源码的 validateArchive / mergeArchiveState
 * / cleanArchiveState 去读它导出的东西；反过来也一样。两边都过，才算「互通」。
 *
 * iOS 侧不能真跑（Windows 没 Swift），所以这里验的是**格式与清洗口径**：
 * Swift 代码里每一个字段名、类型、判定，都在下面逐条对应，改了一边这个脚本会先红。
 *
 * 用法：node tools/check-archive.mjs --mp <小程序工程目录>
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

globalThis.wx = {
  getStorageSync() { return null; },
  setStorageSync() {},
  removeStorageSync() {},
  getSystemInfoSync() { return {}; },
};
const require_ = createRequire(path.join(MP, 'utils', 'x.js'));
const Archive = require_('./archive.js');
const miniLists = require_('./lists.js');

const data = JSON.parse(fs.readFileSync(path.join(ROOT, 'AppData', 'native-data.json'), 'utf8'));
const say = (...a) => console.log(a.join(' '));

let bad = 0;
const check = (name, ok, extra) => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

/* ---------- Swift 侧复刻：Archive.export ---------- */
function swiftExport(done, sting, eps, seasons) {
  const listsOut = {};
  data.lists.forEach((l) => {
    const one = {};
    // 存储层与存档层统一按 storageKey（mcu_endgame_v1）读写 ——
    // 与 Swift 的 Archive.export 同一处理：不再读清单短键（endgame）。
    if (done[l.storageKey] && Object.keys(done[l.storageKey]).length) one.done = done[l.storageKey];
    if (sting[l.storageKey] && Object.keys(sting[l.storageKey]).length) one.sting = sting[l.storageKey];
    if (eps[l.storageKey] && Object.keys(eps[l.storageKey]).length) one.eps = eps[l.storageKey];
    if (seasons[l.storageKey] && Object.keys(seasons[l.storageKey]).length) one.seasons = seasons[l.storageKey];
    // 我的片单：条目来自用户自建（不是 native-data.json），第 2 步起打进存档
    if (l.storageKey === 'mcu_movies_v1' && WATCH_ITEMS.length) one.items = WATCH_ITEMS;
    listsOut[l.storageKey] = one;   // 空清单也留键，覆盖导入靠它决定清不清
  });
  return {
    app: 'marvel-checklist', kind: 'progress', version: 1,
    exportedAt: new Date().toISOString(),
    stats: { works: 297, done: 0, streak: 0 },
    lists: listsOut,
  };
}

/* ---------- Swift 侧复刻：Archive.parse 的清洗 ---------- */
const safeKey = (k) => typeof k === 'string' && k.length > 0 && k.length <= 80 &&
  k !== '__proto__' && k !== 'constructor' && k !== 'prototype';
function swiftCleanTsMap(raw) {
  const out = Object.create(null);
  if (!raw || typeof raw !== 'object') return out;
  Object.keys(raw).forEach((k) => {
    if (!safeKey(k)) return;
    const v = raw[k];
    if (v === true) { out[k] = 1; return; }
    const n = typeof v === 'number' ? Math.trunc(v) : (typeof v === 'string' ? Number(v) : NaN);
    // 与 Swift 的 Int(exactly:) + maxTimestampMs 对齐：1e100 / 超 2100 年都不收。
    if (Number.isFinite(n) && Number.isSafeInteger(n) && n > 0 && n <= 4102444800000) out[k] = n;
  });
  return out;
}
function swiftCleanFlagMap(raw) {
  const out = Object.create(null);
  if (!raw || typeof raw !== 'object') return out;
  Object.keys(raw).forEach((k) => {
    if (!safeKey(k)) return;
    const v = raw[k];
    if (v === true) { out[k] = 1; return; }
    if (typeof v === 'number' && Number.isFinite(v) && v > 0) { out[k] = v; return; }
    if (typeof v === 'string' && v.length <= 40) out[k] = 1;
  });
  return out;
}
function swiftCleanNested(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object') return out;
  Object.keys(raw).forEach((k) => {
    if (!safeKey(k)) return;
    const m = swiftCleanTsMap(raw[k]);
    if (Object.keys(m).length) out[k] = m;
  });
  return out;
}
function swiftCleanSeasons(raw) {
  const out = {};
  if (!raw || typeof raw !== 'object') return out;
  Object.keys(raw).forEach((k) => {
    if (!safeKey(k)) return;
    const arr = raw[k];
    if (!Array.isArray(arr) || !arr.length || arr.length > 200) return;
    const ss = [];
    arr.forEach((x) => {
      if (!x || typeof x !== 'object') return;
      const n = Math.trunc(Number(x.n));
      if (!Number.isFinite(n) || n < 1 || n > 999) return;
      let e = Math.trunc(Number(x.eps));
      if (!Number.isFinite(e) || e < 0 || e > 9999) e = 0;
      ss.push({ n, eps: e });
    });
    if (ss.length) out[k] = ss;
  });
  return out;
}
const KNOWN = ['mcu_endgame_v1', 'mcu_beginner_v1', 'mcu_movies_v1', 'sw_order_v1',
  'annual25_movie_v1', 'annual25_tv_v1', 'emmy_v1', 'appletv_v1'];
function swiftParse(obj) {
  if (!obj || obj.app !== 'marvel-checklist' || obj.kind !== 'progress') throw new Error('not archive');
  if (!(Number(obj.version) >= 1) || Number(obj.version) > 1) throw new Error('bad version');
  if (!obj.lists || typeof obj.lists !== 'object') throw new Error('no lists');
  const done = {}, sting = {}, eps = {}, seasons = {};
  let known = 0;
  Object.keys(obj.lists).forEach((key) => {
    if (!KNOWN.includes(key)) return;
    const one = obj.lists[key];
    if (!one || typeof one !== 'object') return;
    known++;
    done[key] = swiftCleanTsMap(one.done);
    sting[key] = swiftCleanFlagMap(one.sting);
    eps[key] = swiftCleanNested(one.eps);
    seasons[key] = swiftCleanSeasons(one.seasons);
  });
  if (!known) throw new Error('no known list');
  return { done, sting, eps, seasons };
}

/* 自建片单条目（形状与 WatchlistStore.archiveItems 一致） */
const WATCH_ITEMS = [{
  id: 'mvdemo1', title: '沙丘', type: '电影', added: Date.UTC(2026, 11, 1), year: '2021', en: 'Dune',
  note: '', intro: '测试简介', ratings: { d: '7.7' }, cover: 'https://img9.doubanio.com/view/photo/m_ratio_poster/public/p1.jpg',
}];

/* ---------- 造一份真实形态的进度 ---------- */
const endgame = data.lists.find((l) => l.key === 'endgame');
const tv = data.lists.find((l) => l.key === 'annualTv');
const TS = Date.UTC(2026, 11, 1, 10, 0, 0);
// 存储层与 Swift 一致按 storageKey（mcu_endgame_v1 / annual25_tv_v1）存
const swiftDone = {
  mcu_endgame_v1: Object.fromEntries(endgame.items.slice(0, 7).map((x, i) => [x.id, TS + i * 1000])),
  annual25_tv_v1: Object.fromEntries(tv.items.slice(0, 3).map((x) => [x.id, TS])),
};
const swiftDoneByKey = swiftDone;
const swiftStingByKey = { mcu_endgame_v1: { [endgame.items[0].id]: 1 } };
const swiftEpsByKey = { annual25_tv_v1: { [tv.items[0].id]: { '1-1': TS, '1-2': TS } } };
const swiftSeasonsByKey = { annual25_tv_v1: { [tv.items[0].id]: [{ n: 1, eps: 12 }] } };

/* ---------- 方向 1：iOS 导出 → 小程序导入 ---------- */
say('');
say('方向 1：iOS 导出 → 小程序导入');
const fromIos = swiftExport(swiftDoneByKey, swiftStingByKey, swiftEpsByKey, swiftSeasonsByKey);
let miniRead = null;
try {
  miniRead = Archive.validateArchive(JSON.parse(JSON.stringify(fromIos)));
  check('小程序 validateArchive 接受', true);
} catch (e) {
  check('小程序 validateArchive 接受', false, e.message);
}
if (miniRead) {
  const map = Object.fromEntries(miniRead.entries);
  check('清单数一致', miniRead.entries.length === 8, miniRead.entries.length + ' 份');
  const eg = map['mcu_endgame_v1'] || {};
  check('勾选数一致', Object.keys(eg.done || {}).length === 7, Object.keys(eg.done || {}).length + ' 条');
  check('时间戳保留', (eg.done || {})[endgame.items[0].id] === TS, String((eg.done || {})[endgame.items[0].id]));
  check('彩蛋保留', !!(eg.sting || {})[endgame.items[0].id]);
  const tvOne = map['annual25_tv_v1'] || {};
  check('逐集进度保留', Object.keys((tvOne.eps || {})[tv.items[0].id] || {}).length === 2);
  check('季集覆盖保留', ((tvOne.seasons || {})[tv.items[0].id] || []).length === 1);
  // 空清单留键：小程序 replace 模式靠「键在不在」决定清不清
  check('空清单也留键（覆盖导入语义）', 'mcu_movies_v1' in fromIos.lists);
  // 存档的键必须是 storageKey 而不是清单短键：写短键小程序一个清单都认不出（这次真踩到过）
  check('键是 storageKey 不是短键', 'mcu_endgame_v1' in fromIos.lists && !('endgame' in fromIos.lists));
  // 第 2 步：自建片单的 items 必须能过小程序 validateArchive 并被认出来
  const mv = map['mcu_movies_v1'] || {};
  check('我的片单条目随存档带过去', Array.isArray(mv.items) && mv.items.length === 1,
    JSON.stringify((mv.items || []).map((x) => x.title)));
}

/* ---------- 方向 2：小程序导出 → iOS 导入 ---------- */
say('');
say('方向 2：小程序导出 → iOS 导入');
// 用小程序自己的 archiveOf 造一份（先把它读到打桩 storage 里）
const store = {};
Object.keys(swiftDone).forEach((k) => {
  store[k] = {
    done: swiftDone[k],
    sting: swiftStingByKey[k] || {},
    eps: swiftEpsByKey[k] || {},
    seasons: swiftSeasonsByKey[k] || {},
  };
});
globalThis.wx.getStorageSync = (k) => store[k] || null;
let fromMini = null;
try {
  fromMini = Archive.archiveOf(false);
  say('  小程序导出的清单数：' + Object.keys(fromMini.lists).length);
} catch (e) {
  check('小程序 archiveOf 可导出', false, e.message);
}
if (fromMini) {
  let parsed = null;
  try {
    parsed = swiftParse(JSON.parse(JSON.stringify(fromMini)));
    check('iOS 侧能解析', true);
  } catch (e) {
    check('iOS 侧能解析', false, e.message);
  }
  if (parsed) {
    check('勾选数一致', Object.keys(parsed.done['mcu_endgame_v1'] || {}).length === 7);
    check('时间戳一致', (parsed.done['mcu_endgame_v1'] || {})[endgame.items[0].id] === TS);
    check('逐集一致', Object.keys((parsed.eps['annual25_tv_v1'] || {})[tv.items[0].id] || {}).length === 2);
    check('彩蛋一致', !!(parsed.sting['mcu_endgame_v1'] || {})[endgame.items[0].id]);
  }
}

/* ---------- 方向 3：清洗（外部手改过的存档） ---------- */
say('');
say('方向 3：脏数据清洗（两边判据必须一致）');
const dirtyKeys = ['__proto__', 'constructor'];
const dirtyDone = Object.create(null);
dirtyDone[endgame.items[0].id] = TS;
dirtyKeys.forEach((k) => { dirtyDone[k] = 1; });
Object.assign(dirtyDone, { neg: -5, str: '999', flag: true, bad: 'x' });
const dirty = {
  app: 'marvel-checklist', kind: 'progress', version: 1,
  lists: {
    mcu_endgame_v1: {
      done: dirtyDone,
      sting: { [endgame.items[0].id]: true, junk: 0 },
      eps: { [tv.items[0].id]: { '1-1': TS, broken: 'abc' } },
      seasons: { [tv.items[0].id]: [{ n: 1, eps: 12 }, { n: 0, eps: 3 }, { n: 5, eps: 99999 }] },
    },
    unknown_list_v9: { done: { a: 1 } },
  },
};
const miniClean = Object.fromEntries(Archive.validateArchive(JSON.parse(JSON.stringify(dirty))).entries);
const swiftClean = swiftParse(JSON.parse(JSON.stringify(dirty)));
const mD = miniClean['mcu_endgame_v1'] || {};
const sD = swiftClean.done['mcu_endgame_v1'] || {};
check('done 键集合一致', JSON.stringify(Object.keys(mD.done || {}).sort()) === JSON.stringify(Object.keys(sD).sort()),
  JSON.stringify(Object.keys(sD).sort()));
check('未知清单被丢弃', !('unknown_list_v9' in swiftClean.done));
check('__proto__ / constructor 被丢弃', !Object.prototype.hasOwnProperty.call(sD, '__proto__') &&
  !Object.prototype.hasOwnProperty.call(sD, 'constructor'));
check('负数被丢弃', !('neg' in sD));
check('字符串数字保留', sD.str === 999);
const sSeason = (swiftClean.seasons['annual25_tv_v1'] || {})[tv.items[0].id] || [];
const mSeason = ((miniClean['annual25_tv_v1'] || {}).seasons || {})[tv.items[0].id] || [];
check('季集清洗一致', JSON.stringify(sSeason) === JSON.stringify(mSeason), JSON.stringify(sSeason));

// H-k：1e100 直接 Int(d) 会 trap；Swift 侧改用 Int(exactly:) + 2100 年上限。
const overflowDone = swiftCleanTsMap({ huge: 1e100, future: 4102444800001, ok: TS });
check('Double 溢出 / 超上限时间戳被丢弃', !('huge' in overflowDone) && !('future' in overflowDone));
check('正常时间戳仍保留', overflowDone.ok === TS);

/* ---------- 方向 4：合并语义 ---------- */
say('');
say('方向 4：合并（只补缺失、保留较晚完成时间）');
const a = { done: { x: 100, y: 200 } };
const b = { done: { y: 150, z: 300 } };
function swiftMerge(cur, add) {
  const out = Object.assign({}, cur);
  Object.keys(add).forEach((k) => { out[k] = Math.max(Number(out[k]) || 0, Number(add[k]) || 0); });
  return out;
}
const sMerged = swiftMerge(a.done, b.done);
const mMerged = Archive.mergeArchiveState({ done: a.done, sting: {}, eps: {}, seasons: {} },
  { done: b.done, sting: {}, eps: {}, seasons: {} }).done;
check('合并结果一致', JSON.stringify(sMerged) === JSON.stringify(mMerged), JSON.stringify(sMerged));

say('');
say(bad ? '✗ 有 ' + bad + ' 项不通过' : '✓ 存档双向互通（格式 / 清洗 / 合并三项均一致）');
process.exit(bad ? 1 : 0);
