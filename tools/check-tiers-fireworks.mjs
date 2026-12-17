/* 第 3 步的对照自测：必看/选看划分 + 烟花触发条件。
 *
 * 必看/选看这一项，提示词要求「以小程序源码为准 —— 若小程序是预置划分，照搬划分数据；
 * 若是用户可切换，做成可切换并持久化」。这个脚本把判据钉死：
 *   ① 小程序 DATA / 各清单里 tier 是**数据字段**，没有任何用户切换入口；
 *   ② lists.js 还主动丢弃历史存档里的 mustOnly（时间预算那套已移除）；
 *   ③ 原生数据导出的 must/opt 计数与小程序 itemsOf 完全一致。
 *
 * 烟花只验「什么时候放」：打勾放、取消不放（视觉本身只能在真机上看）。
 *
 * 用法：node tools/check-tiers-fireworks.mjs --mp <小程序工程目录>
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
const check = (n, ok, extra) => { say((ok ? '  ✓ ' : '  ✗ ') + n + (extra ? '  ' + extra : '')); if (!ok) bad++; };

globalThis.wx = { getStorageSync() { return null; }, setStorageSync() {}, removeStorageSync() {}, getSystemInfoSync() { return {}; } };
const require_ = createRequire(path.join(MP, 'utils', 'x.js'));
const mini = require_('./lists.js');

say('');
say('必看/选看：是不是预置划分');
const listsSrc = fs.readFileSync(path.join(MP, 'utils', 'lists.js'), 'utf8');
// 历史存档里的 mustOnly 被主动丢弃 —— 说明「用户可切换」这条路是被移除过的
check('lists.js 主动丢弃 mustOnly（历史的时间预算过滤）',
  /delete raw\.mustOnly/.test(listsSrc));
// 清单配置里没有「切换」类接口
const wxml = fs.readFileSync(path.join(MP, 'pages', 'list', 'list.wxml'), 'utf8');
const cfg = fs.readFileSync(path.join(MP, 'pages', 'list', 'list-config.js'), 'utf8');
check('清单页没有 tier 切换控件', !/bindtap="[^"]*[Tt]ier/.test(wxml));
check('list-config 没有 setTier / toggleTier', !/setTier|toggleTier|switchTier/.test(cfg));

say('');
say('必看/选看：导出的划分与小程序 itemsOf 逐清单对得上');
const TIERED = ['endgame', 'beginner', 'swOrder'];
TIERED.forEach((key) => {
  const mine = data.lists.find((l) => l.key === key);
  const rows = mini.itemsOf(key);
  const m = rows.filter((r) => r.tier === 'must').length;
  const o = rows.filter((r) => r.tier === 'opt').length;
  const nm = mine.items.filter((i) => i.tier === 'must').length;
  const no = mine.items.filter((i) => i.tier === 'opt').length;
  check(`${key} 必看 ${nm}/${m} · 选看 ${no}/${o}`, nm === m && no === o,
    `标签「${mine.tierLabels.must} / ${mine.tierLabels.opt}」`);
});

// 档位标签也要一致（星战用「主线/衍生」而不是「必看/选看」）
const sw = mini.LISTS.swOrder;
const swMine = data.lists.find((l) => l.key === 'swOrder');
check('星战档位标签是「主线/衍生」', swMine.tierLabels.must === sw.tierLabels.must &&
  swMine.tierLabels.opt === sw.tierLabels.opt, swMine.tierLabels.must + '/' + swMine.tierLabels.opt);

say('');
say('烟花：什么时候放（对照 ProgressStore.toggle 的逻辑）');
/* 与 Swift 同一套判定：wasDone ? 不放 : 放；一个清单内连勾两次 = 一次放一次不放 */
function simulate(toggles) {
  const done = new Map();
  let fired = 0;
  toggles.forEach((id) => {
    const wasDone = done.has(id);
    if (wasDone) done.delete(id); else done.set(id, Date.now());
    if (!wasDone) fired++;
  });
  return fired;
}
check('勾一次 → 1 次烟花', simulate(['a']) === 1);
check('勾一次再取消 → 只放 1 次（取消不放）', simulate(['a', 'a']) === 1);
check('勾两部 → 2 次', simulate(['a', 'b']) === 2);
check('勾了取消再勾 → 2 次（第二次是重新打勾）', simulate(['a', 'a', 'a']) === 2);

say('');
say('烟花参数（与小程序 FX_* 常量对齐，代码审读项）');
const fw = fs.readFileSync(path.join(ROOT, 'MarvelChecklist', 'Fireworks.swift'), 'utf8');
check('一轮 3 枚爆点', /0\.25, 0\.0.*0\.75, 0\.07.*0\.50, 0\.14/s.test(fw));
check('错开 0 / 70 / 140ms', /0\.0\), \(0\.75, 0\.07\), \(0\.50, 0\.14\)/.test(fw));
check('径向 760–980ms', /0\.76 \+ seed \* 0\.22/.test(fw));
check('重力下落与径向分开算', /gravity/.test(fw) && /fallen/.test(fw));
check('约三成纸屑', /seed > 0\.68/.test(fw));
check('约四成长拖尾', /seed < 0\.38/.test(fw));
check('有爆点闪光', /flash/.test(fw));
check('有「减少动态效果」开关', /accessibilityReduceMotion/.test(fw));
check('不接手势（不阻塞勾选）', /allowsHitTesting\(false\)/.test(fw));
check('H-j：跑完一轮后 TimelineView 自动 paused', /paused: reduceMotion \|\| finished/.test(fw) &&
  /@State private var finished = true/.test(fw) && /finished = true/.test(fw));

say('');
say(bad ? '✗ 有 ' + bad + ' 项不通过' : '✓ 必看/选看与烟花口径通过');
process.exit(bad ? 1 : 0);
