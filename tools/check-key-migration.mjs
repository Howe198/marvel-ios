/* 打卡键迁移自测：复刻 ProgressStore.migrateShortKeysIfNeeded 的规则。
 *
 * 背景：p11 及更早版本把清单短键（endgame）当存储键写，统计/徽章/导出读的是
 * storageKey（mcu_endgame_v1）。迁移必须逐 id 合并、删除短键、可重复执行。
 *
 * 本机没有 Swift，这里只验规则；Swift 侧字段与分支在脚本末尾做静态核对。
 * 用法：node tools/check-key-migration.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const data = JSON.parse(fs.readFileSync(path.join(ROOT, 'AppData', 'native-data.json'), 'utf8'));
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra) => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra === undefined ? '' : '  ' + extra));
  if (!ok) bad++;
};
const clone = (x) => JSON.parse(JSON.stringify(x));

const pairs = data.lists
  .filter((l) => l.key !== l.storageKey)
  .map((l) => [l.key, l.storageKey]);

function unionIds(table) {
  const out = new Set();
  Object.values(table || {}).forEach((m) => Object.keys(m).forEach((id) => out.add(id)));
  return [...out].sort();
}

/* 与 Swift 同规则：
 *   done 同 id 取 max；eps 同 id/同集取 max；
 *   sting / seasons 同 id 长键优先，长键没有才补短键；
 *   短键一律删除；空表不制造空长键。 */
function migrate(state) {
  const done = clone(state.done || {});
  const sting = clone(state.sting || {});
  const eps = clone(state.eps || {});
  const seasons = clone(state.seasons || {});
  let changed = false;

  for (const [short, long] of pairs) {
    if (Object.prototype.hasOwnProperty.call(done, short)) {
      const map = done[short];
      delete done[short];
      if (Object.keys(map).length) {
        const target = done[long] || {};
        Object.keys(map).forEach((id) => {
          target[id] = Math.max(target[id] || 0, map[id] || 0);
        });
        done[long] = target;
      }
      changed = true;
    }
    if (Object.prototype.hasOwnProperty.call(sting, short)) {
      const map = sting[short];
      delete sting[short];
      if (Object.keys(map).length) {
        const target = sting[long] || {};
        Object.keys(map).forEach((id) => {
          if (target[id] === undefined) target[id] = map[id];
        });
        sting[long] = target;
      }
      changed = true;
    }
    if (Object.prototype.hasOwnProperty.call(eps, short)) {
      const map = eps[short];
      delete eps[short];
      if (Object.keys(map).length) {
        const target = eps[long] || {};
        Object.keys(map).forEach((id) => {
          const cur = target[id] || {};
          Object.keys(map[id]).forEach((ep) => {
            cur[ep] = Math.max(cur[ep] || 0, map[id][ep] || 0);
          });
          target[id] = cur;
        });
        eps[long] = target;
      }
      changed = true;
    }
    if (Object.prototype.hasOwnProperty.call(seasons, short)) {
      const map = seasons[short];
      delete seasons[short];
      if (Object.keys(map).length) {
        const target = seasons[long] || {};
        Object.keys(map).forEach((id) => {
          if (target[id] === undefined) target[id] = map[id];
        });
        seasons[long] = target;
      }
      changed = true;
    }
  }
  return { done, sting, eps, seasons, changed };
}

const before = {
  done: {
    endgame: { a: 100, b: 200 },
    mcu_endgame_v1: { a: 300, c: 400 },
    annualTv: { tv1: 50 },
    annual25_tv_v1: { tv1: 80, tv2: 90 },
    movies: { mv1: 10 },
    mcu_movies_v1: { mv2: 20 },
  },
  sting: {
    endgame: { a: 1, b: 1 },
    mcu_endgame_v1: { a: 5 },
    annualTv: { tv1: 1 },
    annual25_tv_v1: {},
  },
  eps: {
    annualTv: { tv1: { '1-1': 100, '1-2': 200 }, tv2: { '1-1': 50 } },
    annual25_tv_v1: { tv1: { '1-2': 300 } },
  },
  seasons: {
    annualTv: { tv1: [{ n: 1, eps: 8 }], tv2: [{ n: 2, eps: 4 }] },
    annual25_tv_v1: { tv1: [{ n: 1, eps: 10 }] },
  },
};

const beforeUnion = {
  done: unionIds(before.done),
  sting: unionIds(before.sting),
  eps: unionIds(before.eps),
  seasons: unionIds(before.seasons),
};

const once = migrate(before);
const twice = migrate(once);

say('迁移规则');
check('短键已删除', !('endgame' in once.done) && !('annualTv' in once.done) && !('movies' in once.done));
check('done 同 id 取较晚时间', once.done.mcu_endgame_v1.a === 300, String(once.done.mcu_endgame_v1.a));
check('done 短键独有 id 保留', once.done.mcu_endgame_v1.b === 200);
check('done 长键独有 id 保留', once.done.mcu_endgame_v1.c === 400);
check('done 第二个清单也并齐', once.done.annual25_tv_v1.tv1 === 80 && once.done.annual25_tv_v1.tv2 === 90);
check('我的片单 done 也迁移', once.done.mcu_movies_v1.mv1 === 10 && once.done.mcu_movies_v1.mv2 === 20);
check('sting 同 id 长键优先', once.sting.mcu_endgame_v1.a === 5);
check('sting 短键独有 id 补入', once.sting.mcu_endgame_v1.b === 1);
check('eps 同集取较晚时间', once.eps.annual25_tv_v1.tv1['1-2'] === 300);
check('eps 短键独有集保留', once.eps.annual25_tv_v1.tv1['1-1'] === 100);
check('eps 短键独有条目保留', once.eps.annual25_tv_v1.tv2['1-1'] === 50);
check('seasons 同 id 长键优先', once.seasons.annual25_tv_v1.tv1[0].eps === 10);
check('seasons 短键独有 id 补入', once.seasons.annual25_tv_v1.tv2[0].eps === 4);

say('\n不丢记录（四张表 id 并集前后一致）');
['done', 'sting', 'eps', 'seasons'].forEach((table) => {
  const after = unionIds(once[table]);
  check(table + ' 并集一致', JSON.stringify(beforeUnion[table]) === JSON.stringify(after),
    beforeUnion[table].length + ' → ' + after.length);
});

say('\n幂等');
check('第二次 changed=false', twice.changed === false);
check('第二次四张表完全一致',
  JSON.stringify({ d: once.done, s: once.sting, e: once.eps, ss: once.seasons }) ===
  JSON.stringify({ d: twice.done, s: twice.sting, e: twice.eps, ss: twice.seasons }));

/* ---------- Archive.export：movies 必须带 eps/seasons ---------- */
function swiftExport(state) {
  const listsOut = {};
  data.lists.forEach((l) => {
    const one = {};
    if (l.storageKey === 'mcu_movies_v1') {
      one.items = [{ id: 'mv1', title: '沙丘' }];
    }
    if (state.done[l.storageKey] && Object.keys(state.done[l.storageKey]).length) one.done = state.done[l.storageKey];
    if (state.sting[l.storageKey] && Object.keys(state.sting[l.storageKey]).length) one.sting = state.sting[l.storageKey];
    if (state.eps[l.storageKey] && Object.keys(state.eps[l.storageKey]).length) one.eps = state.eps[l.storageKey];
    if (state.seasons[l.storageKey] && Object.keys(state.seasons[l.storageKey]).length) one.seasons = state.seasons[l.storageKey];
    listsOut[l.storageKey] = one;
  });
  return listsOut;
}
const TS = Date.UTC(2026, 11, 1, 10, 0, 0);
const exported = swiftExport({
  done: { mcu_movies_v1: { mv1: TS } },
  sting: { mcu_movies_v1: { mv1: 1 } },
  eps: { mcu_movies_v1: { mv1: { '1-1': TS, '1-2': TS } } },
  seasons: { mcu_movies_v1: { mv1: [{ n: 1, eps: 8 }] } },
});
const mvOut = exported.mcu_movies_v1 || {};
say('\n导出：movies 的逐集/季集');
check('movies done 带出', !!mvOut.done && mvOut.done.mv1 === TS);
check('movies eps 带出', !!mvOut.eps && Object.keys(mvOut.eps.mv1 || {}).length === 2);
check('movies seasons 带出', Array.isArray(mvOut.seasons?.mv1) && mvOut.seasons.mv1[0].eps === 8);
check('存档键是 storageKey 不是短键', !('movies' in exported) && 'mcu_movies_v1' in exported);

/* ---------- Swift 静态核对 ---------- */
const library = fs.readFileSync(path.join(ROOT, 'MarvelChecklist', 'Library.swift'), 'utf8');
const archive = fs.readFileSync(path.join(ROOT, 'MarvelChecklist', 'Archive.swift'), 'utf8');
say('\nSwift 源码静态核对');
check('load() 调用迁移', /migrateShortKeysIfNeeded\(\)/.test(library));
check('迁移逐 id 合并 done（max）', /target\[id\] = max\(target\[id\] \?\? 0, ts\)/.test(library));
check('迁移逐集合并 eps（max）', /cur\[ep\] = max\(cur\[ep\] \?\? 0, ts\)/.test(library));
check('迁移保留 v1 老格式路径', /legacy\.mapValues/.test(library));
check('统计/徽章读 storageKey', /done\[list\.storageKey\]/.test(library) &&
  /streak\(for: \[list\.storageKey\]\)/.test(library));
check('Archive 按 storageKey 导出', /progress\.done\[list\.storageKey\]/.test(archive));
check('Archive movies 分支也带 eps/seasons',
  /if list\.storageKey == WatchlistStore\.storageKey[\s\S]*?one\["eps"\][\s\S]*?one\["seasons"\][\s\S]*?continue/.test(archive));
check('没有残留 progress[...][list.key]', !/progress\.(done|eps|sting|seasons)\[list\.key\]/.test(archive));

say('');
say(bad ? '✗ 有 ' + bad + ' 项失败' : '✓ 迁移规则与静态核对全部通过');
process.exit(bad ? 1 : 0);
