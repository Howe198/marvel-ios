/* 专题口径的对照自测：把 Swift 侧 Library.swift / TopicsView.swift 的算法用 Node 复刻一遍，
 * 对着同一份 AppData/native-data.json 算，断言与小程序 utils/lists.js 的 topicSummary/mustStat 一致。
 *
 * 为什么要有这一步：Windows 上没有 Swift 编译器，「专题进度算得对不对」不能靠肉眼。
 * 这里复刻的是**公式**（按 id 去重 + 任一处勾了算已看），小程序那边用真源码跑同一份数据，
 * 两边数字一致才说明口径没漂。Swift 里改公式必须同步改这里，否则两边会对不上。
 *
 * 用法：node tools/check-topic-math.mjs --mp <小程序工程目录>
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

/* ---------- Swift 侧的算法（复刻） ---------- */
function itemsFor(listKey) {
  const l = data.lists.find((x) => x.key === listKey);
  return l ? l.items : [];
}
// ProgressStore.topicStat：按 id 去重，任一处勾了算已看
function topicStat(entries, doneByKey) {
  const seen = new Set();
  const doneIds = new Set();
  entries.forEach((e) => {
    itemsFor(e.list).forEach((it) => {
      seen.add(it.id);
      if ((doneByKey[e.storageKey] || new Set()).has(it.id)) doneIds.add(it.id);
    });
  });
  return { done: doneIds.size, total: seen.size };
}
// ProgressStore.mustStat
function mustStat(storageKey, items, doneByKey) {
  const must = items.filter((i) => i.tier === 'must');
  const done = must.filter((i) => (doneByKey[storageKey] || new Set()).has(i.id)).length;
  return { done, total: must.length };
}
// ProgressStore.daysToRelease：目标日 2026-12-16，向上取整，不小于 0
function daysToRelease(now) {
  const target = new Date(2026, 11, 16, 0, 0, 0);
  return Math.max(0, Math.ceil((target.getTime() - now.getTime()) / 86400000));
}

/* ---------- 小程序侧（真源码） ---------- */
globalThis.wx = {
  getStorageSync() { return null; },
  setStorageSync() {},
  removeStorageSync() {},
  getSystemInfoSync() { return {}; },
};
const require_ = createRequire(path.join(MP, 'utils', 'x.js'));
const mini = require_('./lists.js');

const NL = String.fromCharCode(10);
const say = (...a) => console.log(a.join(' '));

/* 造打卡场景：勾选写进打桩 storage 再读回，
 * 这样小程序侧走的是它自己的 loadState → itemsOf → topicSummary 整条链路。 */
function makeStore(pick) {
  const store = {};
  data.topics.forEach((t) => {
    t.entries.forEach((e) => {
      const chosen = itemsFor(e.list).filter((_, i) => pick(i)).map((x) => x.id);
      if (!chosen.length) return;
      const cur = store[e.storageKey] || { done: {}, sting: {}, eps: {}, seasons: {} };
      chosen.forEach((id) => { cur.done[id] = 1; });
      store[e.storageKey] = cur;
    });
  });
  return store;
}
function doneSetOf(store) {
  const m = {};
  Object.keys(store).forEach((k) => { m[k] = new Set(Object.keys(store[k].done)); });
  return m;
}

function compare(name, store, expect) {
  globalThis.wx.getStorageSync = (k) => store[k] || null;
  const doneByKey = doneSetOf(store);
  say('');
  say('场景：' + name);
  let bad = 0;
  data.topics.forEach((t) => {
    const swift = topicStat(t.entries, doneByKey);
    const miniSum = mini.topicSummary(t.key);
    const same = swift.done === miniSum.done && swift.total === miniSum.total;
    if (!same) bad++;

    let sMustD = 0, sMustT = 0;
    t.entries.filter((e) => e.must).forEach((e) => {
      const r = mustStat(e.storageKey, itemsFor(e.list), doneByKey);
      sMustD += r.done; sMustT += r.total;
    });
    let mMustD = 0, mMustT = 0;
    t.entries.filter((e) => e.must).forEach((e) => {
      const r = mini.mustStat(e.list);
      mMustD += r.done; mMustT += r.total;
    });
    const mustSame = sMustD === mMustD && sMustT === mMustT;
    if (!mustSame) bad++;

    say('  ' + t.key.padEnd(8) +
      ' 专题 ' + String(swift.done).padStart(3) + '/' + String(swift.total).padStart(3) +
      (same ? ' ✓' : ' ✗ 小程序 ' + miniSum.done + '/' + miniSum.total) +
      '  必看 ' + sMustD + '/' + sMustT +
      (mustSame ? ' ✓' : ' ✗ 小程序 ' + mMustD + '/' + mMustT));
  });
  if (expect) {
    const got = topicStat(data.topics.find((x) => x.key === expect.key).entries, doneByKey);
    if (got.done !== expect.done) {
      say('  ✗ ' + expect.key + ' 期望 ' + expect.done + ' 条，实际 ' + got.done);
      bad++;
    }
  }
  return bad;
}

let bad = 0;
bad += compare('全空', makeStore(() => false));

bad += compare('每份清单勾偶数位', makeStore((i) => i % 2 === 0));

bad += compare('全勾', makeStore(() => true));

/* 关键场景：只勾漫威 endgame 全部 40 条。
 * endgame 与 beginner 重叠 40 部 → 漫威专题应是 40/62（那 40 部在两边都算已看）。 */
const endgame = itemsFor('endgame');
const onlyEndgame = {
  mcu_endgame_v1: { done: Object.fromEntries(endgame.map((x) => [x.id, 1])), sting: {}, eps: {}, seasons: {} },
};
bad += compare('只勾漫威 endgame 全部 40 条', onlyEndgame, { key: 'marvel', done: 40 });

// 倒计时：与小程序 topics.js 的公式对拍（目标 2026-12-16，Math.ceil，不为负）
const miniDays = Math.max(0, Math.ceil((new Date(2026, 11, 16).getTime() - Date.now()) / 86400000));
const swiftDays = daysToRelease(new Date());
say('');
say('倒计时：Swift ' + swiftDays + ' 天 / 小程序 ' + miniDays + ' 天' + (swiftDays === miniDays ? ' ✓' : ' ✗'));
if (swiftDays !== miniDays) bad++;

say('');
say(bad ? '✗ 有 ' + bad + ' 项口径不一致' : '✓ 专题口径与小程序一致');
process.exit(bad ? 1 : 0);
