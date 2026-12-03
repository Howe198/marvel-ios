/* 从小程序源码导出一份原生端可直接解码的数据文件。
 *
 * 为什么要有这一步：iOS 端是原生实现，不能再靠 WKWebView 去跑 pages.dev 的页面，
 * 但**数据必须与小程序同源**——否则两端口径会漂。所以数据不手抄，从 utils/lists.js
 * 直接导出，产物 AppData/native-data.json 入库，改了源就重跑本脚本。
 *
 * 导出两份东西：
 *   lists  8 个清单（片单 tab 用，2026-11 首版就有）
 *   topics 5 个专题（专题 tab 用，2026-12-01 加）—— 元信息 + 条目 + 子清单入口
 * 两者共用**同一批条目对象**，id 就是小程序的条目 id：专题里勾的和清单里勾的是同一条。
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
const ENRICH = path.join(ROOT, 'AppData', 'douban-enrich.json');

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
const { TOPICS, TOPIC_ORDER } = require_('./topics.js');
const TOPIC_DATA = require_('./topics-data.js');

/* 专题的数据变量名 → 该专题的条目数组。键取自 utils/topics.js 的 TOPICS[key]，
 * 值与 topics-data.js 的导出名一一对应（小程序 lists.js 里也是这么拼的）。 */
const TOPIC_SOURCE = {
  marvel: null,          // 漫威专题不另存数据：两个子清单的条目本来就在 DATA 里
  sw: 'STAR_WARS',
  annual: 'ANNUAL_2025',
  emmy: 'EMMY',
  appletv: 'APPLETV',
};

/* 封面：源数据里是豆瓣地址，原生端用本地图（与网页版同一批 501 张）。
 * 取地址里的 p 编号，映射成 p<id>.jpg；映射不到就留空，UI 显示占位块，不猜图。 */
const localCover = (raw) => {
  const s = String(raw || '');
  const m = /(p\d+)\.jpg/.exec(s);
  if (!m) return '';
  const name = m[1] + '.jpg';
  return fs.existsSync(path.join(IMG_DIR, name)) ? 'img/' + name : '';
};

/* 专题用的插画图标（漫威那两张抠好的 PNG）。小程序里是 /images/xxx.png 的绝对路径，
 * 原生端拷进 AppData/images/，路径相对 AppData（与封面同一个根）。找不到就退回字符图标。 */
const localTopicImg = (raw) => {
  const name = path.basename(String(raw || ''));
  if (!name) return '';
  const dst = path.join(ROOT, 'AppData', 'images', name);
  const src = path.join(MP, 'images', name);
  if (!fs.existsSync(dst) && fs.existsSync(src)) fs.copyFileSync(src, dst);
  return fs.existsSync(dst) ? 'images/' + name : '';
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

/* 缓存读在 toItem 之前：missing 文件时就是空表，导出行为与以前完全一致。 */
let ENRICH_MAP = {};
if (fs.existsSync(ENRICH)) {
  try { ENRICH_MAP = JSON.parse(fs.readFileSync(ENRICH, 'utf8')); } catch { ENRICH_MAP = {}; }
}

const lists = [];
let total = 0;
let missingCover = 0;

/* 一条源数据 → 原生条目。清单与专题共用这一个函数，形状完全一致 ——
 * 同一部片在清单里和在专题里除了 id 之外没有区别，UI 才能复用同一套卡片。 */
/* 季集结构归一化：源数据里 seasons 可能是 [{n,eps}]、[12] 或 {n,eps}，
 * 原生端只认 [{n, eps}]，这里统一成一种形状（与 resolve.normSeasons 同一思路）。 */
const seasonList = (raw) => {
  if (!Array.isArray(raw)) return [];
  const out = [];
  raw.forEach((s, i) => {
    const n = int(s && typeof s === 'object' ? s.n : s);
    const eps = int(s && typeof s === 'object' ? s.eps : 0);
    out.push({ n: Number.isFinite(n) && n > 0 ? n : i + 1, eps: Number.isFinite(eps) && eps > 0 ? eps : 0 });
  });
  return out;
};

const toItem = (x, i, labels) => {
  /* 补全数据（tools/douban-enrich.mjs 的缓存）：只在源数据没有真值时填，
   * 源数据已有的片长/地区/评分等一律不覆盖。 */
  const e = ENRICH_MAP[str(x.id)] || {};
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
    /* 简介：源数据里大部分条目没有 intro（漫威那批只有 why），有就导出，
     * 详情页据此显示；没有时详情页不留空白段，只显示 why + 评分。 */
    intro: str(x.intro) || str(e.intro),
    /* 演员表与类型：源数据没有，来自豆瓣 rexxar 详情；取不到就是空数组，界面不显示。 */
    cast: Array.isArray(e.cast) ? e.cast.map(str).filter(Boolean) : [],
    genres: Array.isArray(e.genres) ? e.genres.map(str).filter(Boolean) : [],
    /* 彩蛋数：null = 不知道（不显示），0 = 明确无彩蛋。详情页照小程序的口径显示。 */
    stinger: typeof x.stinger === 'number' ? x.stinger : null,
    d: str((x.ratings || {}).d),
    r: str((x.ratings || {}).r),
    i: str((x.ratings || {}).i),
    min: int(x.min),
    seasonsText: seasonText(x),
    seasonList: seasonList(x.seasons),
    cover,
  };
};

/* 清单内顺序 = 小程序 itemsOf 的顺序（按各清单配置的 ordKey 排好）。
 * 原生端按数组顺序渲染，不再自己排序 —— 两端的先后必须一致。 */
for (const key of Object.keys(LISTS)) {
  const cfg = LISTS[key] || {};
  const rows = itemsOf(key) || [];
  const labels = cfg.tierLabels || {};
  const items = rows.map((x, i) => toItem(x, i, labels));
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
    badges: (cfg.badges || []).map((b) => ({
      i: str(b.i), n: str(b.n), kind: str(b.kind),
      ...(b.need != null ? { need: int(b.need) } : {}),
    })),
    foot: str(cfg.foot),
    hero: { h1: str((cfg.heroTxt || {}).h1), sub: str((cfg.heroTxt || {}).sub), date: str((cfg.heroTxt || {}).date), note: str((cfg.heroTxt || {}).note) },
    count: items.length,
    items,
  });
}

/* ---------- 专题 ----------
 * 专题的条目都挂在某个清单下（星战 24 部 = swOrder，年度榜 99 条 = 两个年度榜，
 * 艾美 20 = emmy，Apple TV+ 92 = appletv），所以条目本身**不重复导出第二份**：
 * 原生端拿 itemIds 去 lists 里按 id 找同一条，勾的就是同一条，打卡状态天然互通。
 * 漫威专题（marvel）没有自己的数据：它的两个入口就是 endgame / beginner 两个清单。
 */
const topics = TOPIC_ORDER.map((key) => {
  const cfg = TOPICS[key] || {};
  const entries = (cfg.entries || []).map((e) => {
    const list = lists.find((l) => l.key === e.list);
    return {
      list: str(e.list),
      title: str((list || {}).title),
      sub: str((list || {}).sub),
      tone: str(e.tone) || 'blue',
      icon: str(e.icon),
      img: localTopicImg(e.img),
      must: !!e.must,
      countdown: !!e.countdown,
      meta: str(e.meta),
      storageKey: str((list || {}).storageKey),
      count: list ? list.count : 0,
    };
  });
  /* 专题条目 id：该专题的条目 id 列表。漫威是两个子清单的并集，按子清单顺序去重
   * （与小程序 topicSummary 的 seen 去重同一口径）。 */
  const ids = [];
  const seen = {};
  const pushIds = (arr) => (arr || []).forEach((x) => {
    const id = str(x.id);
    if (!id || seen[id]) return;
    seen[id] = 1;
    ids.push(id);
  });
  if (TOPIC_SOURCE[key]) pushIds(TOPIC_DATA[TOPIC_SOURCE[key]]);
  else entries.forEach((e) => {
    const list = lists.find((l) => l.key === e.list);
    pushIds(list ? list.items : []);
  });

  return {
    key: str(cfg.key || key),
    navTitle: str(cfg.navTitle),
    tip: str(cfg.tip),
    icon: str((cfg.home || {}).icon),
    title: str((cfg.home || {}).title),
    cls: str((cfg.home || {}).cls),
    itemIds: ids,
    itemCount: ids.length,
    entries,
  };
});
const topicItemIds = new Set();
topics.forEach((t) => t.itemIds.forEach((id) => topicItemIds.add(id)));

const out = {
  generatedAt: new Date().toISOString(),
  source: path.basename(MP),
  release: '2026-12-16',
  listCount: lists.length,
  itemCount: total,
  topicCount: topics.length,
  topicItemCount: topicItemIds.size,
  lists,
  topics,
};

fs.mkdirSync(path.dirname(OUT), { recursive: true });
fs.writeFileSync(OUT, JSON.stringify(out, null, 1) + '\n', 'utf8');
const kb = (fs.statSync(OUT).size / 1024).toFixed(0);
console.log('已写入 ' + path.relative(ROOT, OUT));
console.log('清单 ' + lists.length + ' 个 / 条目 ' + total + ' 条 / ' + kb + 'KB');
if (missingCover) console.log('无本地封面的条目：' + missingCover + ' 条（界面显示占位，不猜）');
console.log('专题 ' + topics.length + ' 个 / 去重条目 ' + topicItemIds.size + ' 条');
const uniqItems = [...new Map(lists.flatMap((l) => l.items).map((x) => [x.id, x])).values()];
const pickN = (f) => uniqItems.filter(f).length;
console.log('补全覆盖 / ' + uniqItems.length + ' 条：简介 ' + pickN((x) => !!x.intro)
  + ' · 主演 ' + pickN((x) => x.cast.length) + ' · 类型 ' + pickN((x) => x.genres.length));

/* 自检：专题引用的每个 id 都必须在清单里存在。
 * 少了就是「专题里点不开 / 勾不上」，而这在 CI 里不报错、装到手机上才发现 —— 宁可导出就失败。 */
const listItemIds = new Set();
lists.forEach((l) => l.items.forEach((x) => listItemIds.add(x.id)));
const orphans = [];
topics.forEach((t) => t.itemIds.forEach((id) => { if (!listItemIds.has(id)) orphans.push(t.key + ':' + id); }));
if (orphans.length) {
  console.error('专题条目在清单里找不到同 id 的条目：' + orphans.slice(0, 10).join(', '));
  process.exit(1);
}
