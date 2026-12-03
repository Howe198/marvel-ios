/* 固定片库资料补全（第八批第 1 步）。
 *
 * 为什么要有这一步：AppData/native-data.json 里的条目来自小程序 utils/lists.js，
 * 那份源数据只有片名/年份/评分/季集，**intro 全空、没有演员表也没有类型**。
 * 第三批做的是「运行时按需补」（详情页打开时现查豆瓣），固定片库毕竟只有 297 条，
 * 每次装机后第一遍点进详情都要等网络、还可能被限流 —— 所以改成导出时一次性补全。
 *
 * 口径（与 App 运行时 DoubanClient.detail(title:year:) 一致，只放宽一处）：
 *   · suggest 拿候选 → 片名归一化后**完全相等**才算命中，不做模糊匹配；
 *   · 数据里的剧集片名常常不带季（「狄金森」），suggest 里是「狄金森 第一季」，
 *     所以比较时两边都去掉「第N季 / Season N / 第N部」后缀再比；
 *   · 两边都有年份时**年份必须相等**（同名不同年不算命中）；
 *   · 命中后取 rexxar 详情拿 intro / actors / genres，取不到就记 miss，不编。
 *
 * 缓存 AppData/douban-enrich.json：命中与未命中都落盘，可断点续跑。
 *
 * 用法：
 *   node tools/douban-enrich.mjs                  # 补全（只查缺的，命中/未命中都跳过）
 *   node tools/douban-enrich.mjs --force          # 全部重查
 *   node tools/douban-enrich.mjs --report         # 只按缓存出覆盖报告，不发请求
 *   node tools/douban-enrich.mjs --gap 800        # 请求间隔（毫秒，默认 600）
 *   node tools/douban-enrich.mjs --limit 20       # 本次最多查多少条（调试用）
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const DATA = path.join(ROOT, 'AppData', 'native-data.json');
const CACHE = path.join(ROOT, 'AppData', 'douban-enrich.json');

const argv = process.argv.slice(2);
const has = (f) => argv.includes(f);
const argOf = (f, dflt) => {
  const i = argv.indexOf(f);
  return i >= 0 && argv[i + 1] ? argv[i + 1] : dflt;
};

const FORCE = has('--force');
const REPORT = has('--report');
const GAP = Math.max(300, parseInt(argOf('--gap', '1200'), 10) || 1200);
const LIMIT = parseInt(argOf('--limit', '0'), 10) || 0;

const UA = 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 '
  + '(KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1';

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

/* ---------- 片名归一化 ---------- */

const SEASON_RE = /第[一二三四五六七八九十百0-9]{1,3}季|[（(]?\bSeason\s*\d+\b[)）]?|第[0-9]{1,2}部/gi;

const stripSeason = (s) => String(s || '').replace(SEASON_RE, '').trim();

/* 只用于比较：全半角归一、去大小写、去空白与标点。
 * 不做同义词/别名映射 —— 映射表越长，错配的口子越大。 */
const cmpKey = (s) => String(s || '')
  .normalize('NFKC')
  .toLowerCase()
  .replace(/[\s　·・:：\-—–_/、,，.。!！?？'"“”‘’()（）\[\]【】]/g, '');

/* 数据里的片名可能带后缀「（加码臻享版）」：只取第一个左括号之前的部分，
 * 与 App 运行时同一处理。 */
const baseTitle = (s) => String(s || '').split(/[（(]/)[0].trim();

const keysOf = (s) => new Set([cmpKey(s), cmpKey(baseTitle(s)), cmpKey(stripSeason(baseTitle(s)))]
  .filter(Boolean));

/* ---------- HTTP ---------- */

let lastAt = 0;
async function throttle() {
  const wait = lastAt + GAP - Date.now();
  lastAt = Date.now();
  if (wait > 0) await sleep(wait);
}

async function get(url, referer, tries = 3) {
  for (let i = 0; i < tries; i++) {
    await throttle();
    try {
      const res = await fetch(url, {
        redirect: 'follow',
        headers: {
          'Content-Type': 'text/plain',
          Referer: referer,
          'User-Agent': UA,
          Accept: 'application/json, text/plain, */*',
        },
        signal: AbortSignal.timeout(25000),
      });
      if (res.status === 200) return await res.text();
      if ([403, 418, 429, 503].includes(res.status)) {
        const back = 8000 * (i + 1);
        console.log('  · HTTP ' + res.status + '，' + (back / 1000) + 's 后重试');
        await sleep(back);
        continue;
      }
      throw new Error('HTTP ' + res.status);
    } catch (e) {
      if (i === tries - 1) throw e;
      await sleep(2000 * (i + 1));
    }
  }
  throw new Error('retry exhausted');
}

/* 候选接口：2026-12-03 实测 `movie.douban.com/j/subject_suggest` 对本机 IP 限流极狠
 * （连续两次就返回空数组，等 20/45s 仍空），而 `m.douban.com/rexxar/api/v2/search/subjects`
 * 连发十几次都正常。返回形状统一成 {id,title,year}，下游匹配代码不用改。
 * 只收纯数字 subject id —— 搜索结果里还混着片单/小组（id 形如 ECGU5TQNA），不是影片。 */
async function suggest(term) {
  const url = 'https://m.douban.com/rexxar/api/v2/search/subjects?q=' + encodeURIComponent(term)
    + '&type=movie&count=10';
  const txt = await get(url, 'https://m.douban.com/');
  const j = JSON.parse(txt);
  const items = ((j.subjects || {}).items) || [];
  return items.map((it) => {
    const t = it.target || {};
    return { id: String(t.id || ''), title: String(t.title || ''), year: String(t.year || '') };
  }).filter((c) => /^\d+$/.test(c.id) && !!c.title);
}

/* 豆瓣限流时不报错，而是**返回空数组** —— 这是本脚本最容易误判成「未收录」的地方。
 * 空结果一律当作可疑：隔 20s / 45s 再问，仍空才认（并记录原因）。 */
async function suggestRetry(term) {
  let last = [];
  for (let i = 0; i < 2; i++) {
    last = await suggest(term);
    if (last.length) return last;
    if (i === 0) {
      console.log('  · 候选为空（疑似限流），8s 后再问');
      await sleep(8000);
    }
  }
  return last;
}

async function detailApi(id) {
  const txt = await get('https://m.douban.com/rexxar/api/v2/movie/' + id, 'https://m.douban.com/');
  return JSON.parse(txt);
}

const collapse = (s) => String(s == null ? '' : s).replace(/[\r\n\t]+/g, ' ').replace(/\s{2,}/g, ' ').trim();

/* ---------- 匹配 ---------- */

function pick(item, list) {
  const want = keysOf(item.title);
  const year = String(item.year || '').trim();
  const cands = list.filter((c) => {
    if (!c || !c.title || !c.id) return false;
    const ck = keysOf(c.title);
    for (const k of want) if (ck.has(k)) return true;
    return false;
  });
  if (!cands.length) return { hit: null, reason: 'no-title-match' };

  /* 年份：两边都有就必须相等；候选缺年份时只接受标题**完全**相等的那条 */
  const exactYear = cands.filter((c) => {
    const cy = String(c.year || '').trim();
    if (year && cy) return cy === year;
    return cmpKey(c.title) === cmpKey(item.title) || cmpKey(baseTitle(c.title)) === cmpKey(baseTitle(item.title));
  });
  if (!exactYear.length) return { hit: null, reason: 'year-mismatch' };

  /* 多条同分（同一部剧的多个季）：优先第 1 季，再按 episode 多、id 升序，保证可重复 */
  const seasonOf = (t) => {
    const m = /第([一二三四五六七八九十0-9]{1,3})季/.exec(String(t || ''))
      || /Season\s*(\d+)/i.exec(String(t || ''));
    if (!m) return 1;
    const cn = { 一: 1, 二: 2, 三: 3, 四: 4, 五: 5, 六: 6, 七: 7, 八: 8, 九: 9, 十: 10 };
    return cn[m[1]] || parseInt(m[1], 10) || 1;
  };
  exactYear.sort((a, b) => seasonOf(a.title) - seasonOf(b.title)
    || (parseInt(b.episode, 10) || 0) - (parseInt(a.episode, 10) || 0)
    || String(a.id).localeCompare(String(b.id)));
  return { hit: exactYear[0], reason: '' };
}

/* ---------- 主流程 ---------- */

const data = JSON.parse(fs.readFileSync(DATA, 'utf8'));
const uniq = new Map();
for (const l of data.lists || []) for (const it of l.items || []) if (!uniq.has(it.id)) uniq.set(it.id, it);
const items = [...uniq.values()];

let cache = {};
if (fs.existsSync(CACHE)) {
  try { cache = JSON.parse(fs.readFileSync(CACHE, 'utf8')); } catch { cache = {}; }
}
const save = () => fs.writeFileSync(CACHE, JSON.stringify(cache, null, 1) + '\n', 'utf8');

const need = (it) => !it.intro || !Array.isArray(it.cast) || !it.cast.length;

if (REPORT) {
  const miss = [];
  let intro = 0; let cast = 0; let genres = 0;
  for (const it of items) {
    const e = cache[it.id];
    if (e && e.intro) intro++;
    if (e && e.cast && e.cast.length) cast++;
    if (e && e.genres && e.genres.length) genres++;
    if (!e || e.miss) miss.push(it.title + ' (' + it.year + ') — ' + ((e && e.reason) || 'not-fetched'));
  }
  console.log('条目 ' + items.length + ' 条');
  console.log('简介 ' + intro + ' / 演员表 ' + cast + ' / 类型 ' + genres);
  console.log('未命中 ' + miss.length + ' 条');
  miss.forEach((m) => console.log('  ' + m));
  process.exit(0);
}

/* 只重试「没查过」「网络失败」「候选为空」这三类；真正的未命中（no-title-match /
 * year-mismatch / empty-detail）不重复打扰豆瓣。 */
const retryMiss = (e) => !!e && !!e.miss && /^(http:|empty-suggest)/.test(String(e.reason || ''));
const todo = items.filter((it) => FORCE || !cache[it.id] || retryMiss(cache[it.id]) || need(it));
console.log('待查 ' + todo.length + ' / ' + items.length + ' 条（间隔 ' + GAP + 'ms）');

let done = 0;
let hitN = 0;
const total = LIMIT ? Math.min(LIMIT, todo.length) : todo.length;
for (const it of todo) {
  if (LIMIT && done >= LIMIT) break;
  done++;
  const tag = '[' + done + '/' + total + '] ' + it.title + ' (' + it.year + ')';
  if (!it.title || String(it.title).trim().length < 2) {
    cache[it.id] = { miss: true, reason: 'bad-title', at: new Date().toISOString() };
    console.log(tag + ' → 片名太短，跳过');
    continue;
  }
  try {
    const list = await suggestRetry(it.title);
    const { hit, reason } = pick(it, list);
    if (!hit) {
      cache[it.id] = { miss: true, reason: list.length ? reason : 'empty-suggest', at: new Date().toISOString(), tried: it.title };
      console.log(tag + ' → 未命中（' + (list.length ? reason : 'empty-suggest') + '，候选 ' + list.length + '）');
      if (!list.length) { console.log('  · 连续空结果，全局暂停 60s'); await sleep(60000); }
    } else {
      const d = await detailApi(hit.id);
      const intro = collapse(d.intro);
      const cast = (d.actors || []).map((a) => collapse(a && a.name)).filter(Boolean).slice(0, 8);
      const genres = (d.genres || []).map((g) => collapse(g)).filter(Boolean);
      if (!intro && !cast.length && !genres.length) {
        cache[it.id] = { miss: true, reason: 'empty-detail', doubanId: String(hit.id), at: new Date().toISOString() };
        console.log(tag + ' → 详情为空');
      } else {
        cache[it.id] = {
          doubanId: String(hit.id),
          title: collapse(d.title) || collapse(hit.title),
          year: String(d.year || hit.year || ''),
          intro: intro.slice(0, 600),
          cast,
          genres,
          at: new Date().toISOString(),
        };
        hitN++;
        console.log(tag + ' → 命中 ' + cache[it.id].title + ' / ' + cache[it.id].year + ' · intro '
          + intro.length + ' 字 · 主演 ' + cast.length + ' · 类型 ' + genres.length);
      }
    }
  } catch (e) {
    cache[it.id] = { miss: true, reason: 'http:' + (e && e.message ? e.message : 'error'), at: new Date().toISOString() };
    console.log(tag + ' → 请求失败（' + (e && e.message) + '）');
  }
  if (done % 10 === 0) save();
  await sleep(GAP);
}
save();

const miss = items.filter((it) => !cache[it.id] || cache[it.id].miss).length;
console.log('本轮命中 ' + hitN + ' 条；缓存里未命中合计 ' + miss + ' 条');
