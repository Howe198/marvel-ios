/* 从小程序源码导出一份原生端可直接解码的数据文件。
 *
 * 为什么要有这一步：iOS 端是原生实现，不能再靠 WKWebView 去跑 pages.dev 的页面，
 * 但**数据必须与小程序同源**——否则两端口径会漂。所以数据不手抄，从 utils/lists.js
 * 直接导出，产物 AppData/native-data.json 入库，改了源就重跑本脚本。
 *
 * 用法：
 *   node tools/export-data.mjs                 # 默认读同级的 marvel-checklist
 *   node tools/export-data.mjs --mp <目录>      # 指定小程序工程目录
 *
 * 注意：lists.js 顶部会 require resolve.js / douban.js，这些模块在 require 期间会碰 wx，
 * 所以这里必须先把 global.wx 打桩，再 require。导出的只是静态数据，不触发任何网络请求。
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
const IMG_DIR = path.join(ROOT, 'AppData', 'img');
const OUT = path.join(ROOT, 'AppData', 'native-data.json');

if (!fs.existsSync(path.join(MP, 'utils', 'lists.js'))) {
  console.error('找不到小程序源码：' + MP + '\n用 --mp 指定 marvel-checklist-miniprogram 目录');
  process.exit(1);
}

globalThis.wx = {
  getStorageSync() { return null; },
  setStorageSync() {},
  removeStorageSync() {},
  getSystemInfoSync() { return {}; },
};

const require_ = createRequire(path.join(MP, 'utils', 'x.js'));
const { LISTS, itemsOf } = require_('./lists.js');

/* 封面：源数据里是豆瓣地址，原生端用本地图（与网页版同一批 501 张）。
 * 取地址里的 p 编号，映射成 p<id>.jpg；映射不到就留空，UI 显示占位块，不猜图。 */
const localCover = (raw) => {
  const s = String(raw || '');
  const m = /(p\d+)\.jpg/.exec(s);
  if (!m) return '';
  const name = m[1] + '.jpg';
  return fs.existsSync(path.join(IMG_DIR, name)) ? 'img/' + name : '';
};

const str = (v) => (v == null ? '' : String(v));
const int = (v) => {
  const n = parseInt(String(v), 10);
  return Number.isFinite(n) ? n : null;
};

const seasonText = (x) => {
  if (!Array.isArray(x.seasons) || !x.seasons.length) return '';
  const seasons = x.seasons.length;
  const eps = x.seasons.reduce((a, s) => a + (int(s.eps) || 0), 0);
  return eps ? seasons + ' 季 · ' + eps + ' 集' : seasons + ' 季';
};

const lists = [];
let total = 0;
let missingCover = 0;

for (const key of Object.keys(LISTS)) {
  const cfg = LISTS[key] || {};
  const rows = itemsOf(key) || [];
  const labels = cfg.tierLabels || {};
  const items = rows.map((x, i) => {
    const cover = localCover(x.cover || x.coverSmall);
    if (!cover) missingCover++;
    const tier = str(x.tier) || 'opt';
    return {
      id: str(x.id),
      title: str(x.title),
      en: str(x.en),
      year: str(x.year),
      type: str(x.type),
      tier,
      tierLabel: str(labels[tier]) || '',
      order: int(x.order) != null ? int(x.order) : i,
      why: str(x.why),
      d: str((x.ratings || {}).d),
      r: str((x.ratings || {}).r),
      i: str((x.ratings || {}).i),
      min: int(x.min),
      seasonsText: seasonText(x),
      cover,
    };
  });
  total += items.length;
  lists.push({
    key,
    storageKey: str(cfg.key),
    title: str(cfg.title),
    short: str(cfg.short),
    sub: str(cfg.sub),
    tiers: !!cfg.tiers,
    tierLabels: { must: str(labels.must), opt: str(labels.opt) },
    flatTitle: str(cfg.flatTitle),
    addable: !!cfg.addable,
    hero: { h1: str((cfg.heroTxt || {}).h1), sub: str((cfg.heroTxt || {}).sub), date: str((cfg.heroTxt || {}).date), note: str((cfg.heroTxt || {}).note) },
    count: items.length,
    items,
  });
}

const out = {
  generatedAt: new Date().toISOString(),
  source: path.basename(MP),
  release: '2026-12-16',
  listCount: lists.length,
  itemCount: total,
  lists,
};

fs.mkdirSync(path.dirname(OUT), { recursive: true });
fs.writeFileSync(OUT, JSON.stringify(out, null, 1) + '\n', 'utf8');
const kb = (fs.statSync(OUT).size / 1024).toFixed(0);
console.log('已写入 ' + path.relative(ROOT, OUT));
console.log('清单 ' + lists.length + ' 个 / 条目 ' + total + ' 条 / ' + kb + 'KB');
if (missingCover) console.log('无本地封面的条目：' + missingCover + ' 条（界面显示占位，不猜）');
