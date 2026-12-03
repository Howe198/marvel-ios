/* 专题页去重自测（第八批第 5 步，2026-12-03）。
 *
 * 两件事：
 *   1. 用 AppData/native-data.json 重算 13 张卡的条目集合关系（相同 / 完全包含 / 部分重叠 / 无关），
 *      与 PR 里贴的表逐条对拍 —— 数据一改，这里就红，PR 里的表也就不能装作没变；
 *   2. 静态检查 TopicsView.swift：被吸收的清单键与专题卡优先级、去掉「我的片单」入口卡。
 *
 * 用法：node tools/check-topic-dedupe.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const data = JSON.parse(fs.readFileSync(path.join(root, 'AppData/native-data.json'), 'utf8'));
const view = fs.readFileSync(path.join(root, 'MarvelChecklist/TopicsView.swift'), 'utf8');

let bad = 0;
const ok = (cond, name, extra = '') => {
  console.log((cond ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!cond) bad++;
};

const lists = data.lists || [];
const topics = data.topics || [];
const listByKey = new Map(lists.map((l) => [l.key, l]));
const idsOf = (l) => new Set((l.items || []).map((x) => String(x.id)));

const sets = new Map();
for (const t of topics) {
  const s = new Set();
  for (const e of t.entries || []) {
    const l = listByKey.get(e.list);
    if (l) for (const id of idsOf(l)) s.add(id);
  }
  sets.set('t:' + t.key, s);
}
for (const l of lists) sets.set('l:' + l.key, idsOf(l));

const n = (k) => sets.get(k).size;
const inter = (a, b) => {
  let c = 0;
  for (const id of sets.get(a)) if (sets.get(b).has(id)) c++;
  return c;
};
const rel = (a, b) => {
  const i = inter(a, b);
  if (i === 0) return '无关';
  if (i === n(a) && n(a) === n(b)) return '相同';
  if (i === n(a)) return a + ' ⊂ ' + b;
  if (i === n(b)) return b + ' ⊂ ' + a;
  return '部分重叠';
};

console.log('卡片数量：5 专题 + 8 清单 = 13');
ok(topics.length === 5, '数据里 5 个专题', 'topics=' + topics.length);
ok(lists.length === 8, '数据里 8 份清单', 'lists=' + lists.length);

console.log('\n两两关系（PR 表的关键几行）');
ok(rel('l:endgame', 't:marvel') === 'l:endgame ⊂ t:marvel', '终局之战往后 40 ⊂ 漫威专题 62', rel('l:endgame', 't:marvel'));
ok(n('l:endgame') === 40 && n('t:marvel') === 62, '条数 40 / 62 未变');
ok(rel('t:marvel', 'l:beginner') === '相同', '漫威专题 与 从没看过复联 完全相同', 'n=' + n('t:marvel'));
ok(rel('t:sw', 'l:swOrder') === '相同', '星战专题 与 星战·剧情顺序 完全相同', 'n=' + n('t:sw'));
ok(rel('t:emmy', 'l:emmy') === '相同', '艾美专题 与 艾美·最佳剧集 完全相同', 'n=' + n('t:emmy'));
ok(rel('t:appletv', 'l:appletv') === '相同', 'Apple TV+ 专题 与 其清单 完全相同', 'n=' + n('t:appletv'));
ok(rel('t:annual', 'l:annualMovie') === 'l:annualMovie ⊂ t:annual', '年度·电影 39 ⊂ 年度榜单 99', rel('t:annual', 'l:annualMovie'));
ok(rel('t:annual', 'l:annualTv') === 'l:annualTv ⊂ t:annual', '年度·剧集 60 ⊂ 年度榜单 99', rel('t:annual', 'l:annualTv'));
ok(n('l:movies') === 0, '「我的片单」卡是动态空清单（0 条静态条目）');

console.log('\n去重结果：只剩 5 张专题卡');
const absorbed = ['endgame', 'beginner', 'swOrder', 'annualMovie', 'annualTv', 'emmy', 'appletv'];
for (const key of absorbed) {
  let covered = false;
  for (const t of topics) {
    const tk = 't:' + t.key;
    const i = inter('l:' + key, tk);
    if (i === n('l:' + key)) covered = true;   // 被某个专题完全覆盖（含相同）
  }
  ok(covered, '清单 ' + key + ' 被某个专题完全覆盖 → 可以不出卡');
}

console.log('\nTopicsView.swift 的落点');
ok(/listCardsAbsorbedByTopic: Set<String>/.test(view), '有显式的「被专题吸收的清单键」集合');
const block = view.slice(view.indexOf('listCardsAbsorbedByTopic'), view.indexOf(']', view.indexOf('listCardsAbsorbedByTopic')));
for (const key of absorbed) ok(new RegExp('"' + key + '"').test(block), '集合里有 ' + key);
ok(/!Self\.listCardsAbsorbedByTopic\.contains\(list\.key\)/.test(view), '清单卡按该集合过滤');
ok(/list\.storageKey != WatchlistStore\.storageKey/.test(view), '「我的片单」入口卡已从专题页去掉');
ok(/for topic in store\.topics/.test(view), '专题卡照旧全量输出（专题优先）');
ok(/destination\(card\)/.test(view) && /topic\.singleEntry/.test(view), '单入口专题仍直接 redirect 到清单（点击步数不变）');

console.log('\n数据未动（纯呈现层）');
ok(lists.every((l) => Array.isArray(l.items)), '每份清单仍带 items');
ok(topics.every((t) => Array.isArray(t.entries) && t.entries.length > 0), '每个专题仍带 entries');

console.log('');
console.log(bad === 0 ? '全部通过' : `失败 ${bad} 项`);
process.exit(bad === 0 ? 0 : 1);
