/* 2026-12-04 第八批返工自检：同一张封面被两个不同作品共用（张冠李戴）。
 *
 * 背景：endgame-encore（复联4 加码臻享版）原来用的是复联5 的海报 ——
 * 抓封面时按「片名|年份」搜豆瓣，命中了另一部片的条目。这类错只能靠
 * 「同一个 p 号出现在两个不同作品上」扫出来，所以留成脚本。
 *
 * 判重口径：
 *   · 以封面文件名（img/pNNN.jpg）分组；
 *   · 同一组里把片名归一化：去「第 N 季 / Season N / 全 N 季」后再比；
 *     归一化后仍不同 = 不同作品共用一张封面 → 报错；
 *   · 同一部剧的不同季共用封面不算（归一化后同名）。
 *
 * 用法：node tools/check-cover-dup.mjs [--json]
 */
import fs from 'node:fs';
import path from 'node:path';

const d = JSON.parse(fs.readFileSync(path.join(process.cwd(), 'AppData/native-data.json'), 'utf8'));
const byId = new Map();
d.lists.forEach((l) => l.items.forEach((x) => { if (!byId.has(x.id)) byId.set(x.id, x); }));

const norm = (t) => String(t || '')
  .replace(/\s*第[一二三四五六七八九十\d]+季\s*/g, '')
  .replace(/\s*season\s*\d+\s*/gi, '')
  .replace(/\s*全\s*\d+\s*季\s*/g, '')
  .replace(/[（(].*?[)）]/g, '')
  .trim();

const groups = new Map();
byId.forEach((x) => {
  if (!x.cover) return;
  const key = x.cover.replace(/^img\//, '');
  if (!groups.has(key)) groups.set(key, []);
  groups.get(key).push(x);
});

const bad = [];
groups.forEach((items, cover) => {
  const titles = [...new Set(items.map((x) => norm(x.title)))];
  if (titles.length > 1) {
    bad.push({ cover, items: items.map((x) => `${x.title}（${x.year}，${x.id}）`) });
  }
});

const sharedSameWork = [...groups.values()].filter((items) => {
  const t = [...new Set(items.map((x) => norm(x.title)))];
  return items.length > 1 && t.length === 1;
});

if (process.argv.includes('--json')) {
  console.log(JSON.stringify({ checked: byId.size, covers: groups.size, bad, sharedSameWork: sharedSameWork.length }, null, 1));
} else {
  console.log(`片库条目 ${byId.size} 条 / 封面 ${groups.size} 张`);
  console.log(`同一作品多条目共用封面（不算错）：${sharedSameWork.length} 组`);
  if (!bad.length) {
    console.log('不同作品共用同一封面：0 组');
  } else {
    console.log(`不同作品共用同一封面：${bad.length} 组`);
    bad.forEach((b) => console.log('  ✗ ' + b.cover + ' ← ' + b.items.join(' / ')));
  }
}

process.exit(bad.length ? 1 : 0);
