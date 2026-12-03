/* 第八批第 1 步自检：补全字段（简介 / 主演 / 类型）的形状与覆盖率。
 *
 * 只检查「数据本身说得通」，不检查覆盖率是否够高 —— 覆盖率是补全脚本的产出，
 * 每次跑都会变；但形状错了（cast 不是数组、intro 带换行、主演混进 null）就是 bug。
 *
 * 用法：node tools/check-data-enrich.mjs
 * 退出码：0 = 通过；1 = 形状不合法。
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DATA = path.join(ROOT, 'AppData', 'native-data.json');
const CACHE = path.join(ROOT, 'AppData', 'douban-enrich.json');

let failed = 0;
const check = (ok, msg) => {
  console.log((ok ? '✓ ' : '✗ ') + msg);
  if (!ok) failed++;
};

const d = JSON.parse(fs.readFileSync(DATA, 'utf8'));
const uniq = new Map();
for (const l of d.lists || []) for (const it of l.items || []) if (!uniq.has(it.id)) uniq.set(it.id, it);
const items = [...uniq.values()];

/* 1. 三个字段必须存在且类型正确 */
const badIntro = items.filter((x) => typeof x.intro !== 'string');
const badCast = items.filter((x) => !Array.isArray(x.cast));
const badGenres = items.filter((x) => !Array.isArray(x.genres));
check(!badIntro.length, '每条 intro 都是字符串（坏的 ' + badIntro.length + ' 条）');
check(!badCast.length, '每条都有 cast 数组（坏的 ' + badCast.length + ' 条）');
check(!badGenres.length, '每条都有 genres 数组（坏的 ' + badGenres.length + ' 条）');

/* 2. 内容形状：简介不带换行、不超过 600 字；主演/类型元素非空且不是 "null"/"undefined" */
const badIntroText = items.filter((x) => /[\r\n]/.test(x.intro) || x.intro.length > 600);
const badCastItem = items.filter((x) => (x.cast || []).some((s) => typeof s !== 'string' || !s.trim() || /^(null|undefined)$/.test(s)));
const badGenreItem = items.filter((x) => (x.genres || []).some((s) => typeof s !== 'string' || !s.trim() || /^(null|undefined)$/.test(s)));
check(!badIntroText.length, '简介无换行且 ≤600 字（坏的 ' + badIntroText.length + ' 条）');
check(!badCastItem.length, '主演元素全是非空字符串（坏的 ' + badCastItem.length + ' 条）');
check(!badGenreItem.length, '类型元素全是非空字符串（坏的 ' + badGenreItem.length + ' 条）');

/* 3. 主演数量上限 8（导出脚本 slice(0,8)），超出说明有别的写入路径改过数据 */
const tooManyCast = items.filter((x) => (x.cast || []).length > 8);
check(!tooManyCast.length, '主演最多 8 位（超出的 ' + tooManyCast.length + ' 条）');

/* 4. 覆盖率：只打印，不做门槛 */
const n = items.length;
const withIntro = items.filter((x) => x.intro).length;
const withCast = items.filter((x) => (x.cast || []).length).length;
const withGenres = items.filter((x) => (x.genres || []).length).length;
console.log('覆盖率 / ' + n + ' 条：简介 ' + withIntro + '（' + Math.round(withIntro / n * 100) + '%）'
  + ' · 主演 ' + withCast + '（' + Math.round(withCast / n * 100) + '%）'
  + ' · 类型 ' + withGenres + '（' + Math.round(withGenres / n * 100) + '%）');

/* 5. 有数据就必须能追到豆瓣条目：cache 里有 doubanId，且原片名/年份记在案。
 *    这条是防「手改 JSON 塞了编的内容」—— 补出来的每个字段都必须有出处。 */
if (fs.existsSync(CACHE)) {
  const cache = JSON.parse(fs.readFileSync(CACHE, 'utf8'));
  const orphan = items.filter((x) => (x.intro || (x.cast || []).length || (x.genres || []).length) && !(cache[x.id] && cache[x.id].doubanId));
  check(!orphan.length, '有补全内容的条目都能在缓存里追到豆瓣 subject id（缺 ' + orphan.length + ' 条）');
  const cacheOnly = Object.keys(cache).filter((id) => !uniq.has(id));
  check(!cacheOnly.length, '缓存里没有多余条目（多出 ' + cacheOnly.length + ' 条）');
} else {
  console.log('· 没有 AppData/douban-enrich.json，跳过出处校验');
}

/* 6. 既有红线不回退：条数与封面（CI workflow 里也守，这里再守一遍本地） */
check(n >= 297, '去重条目数 ' + n + ' ≥ 297');
const noCover = items.filter((x) => !x.cover).length;
check(noCover <= 0, '每条都有本地封面（缺 ' + noCover + ' 条）');

if (failed) {
  console.error('自检失败：' + failed + ' 项');
  process.exit(1);
}
console.log('自检通过');
