/* 点播解析自测（第四批第 1 步）。
 *
 * 说明：本机没有 Swift 工具链，CI 只编 Swift、不跑 XCTest；这个脚本用与
 * MarvelChecklist/VodClient.swift 的 VodParser **同一套规则**跑录制数据，
 * 把边界钉住（多源 $$$、多集 #、集名含 $、缺 play_url、空结果、老式结构）。
 * 数据里全部是假域名（example.test），不含任何真实源地址。
 *
 * 用法：node tools/check-vod.mjs
 */
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

// ---- 与 Swift VodParser 同规则的镜像 ----

function str(v) {
  if (typeof v === 'string') return v;
  if (typeof v === 'number') return String(v);
  return '';
}

function splitEpisode(raw) {
  const i = raw.lastIndexOf('$');
  if (i < 0) return { name: raw, url: '' };
  const n = raw.slice(0, i).trim();
  const u = raw.slice(i + 1).trim();
  return { name: n || '正片', url: u };
}

function parseLines(from, url) {
  if (!String(url || '').trim()) return [];
  const names = String(from || '').split('$$$');
  const groups = String(url).split('$$$');
  const out = [];
  groups.forEach((group, i) => {
    const rawName = i < names.length ? names[i].trim() : '';
    const lineName = rawName || `线路${i + 1}`;
    const eps = group.split('#').map((x) => x.trim()).filter(Boolean)
      .map(splitEpisode).filter((e) => e.url);
    if (eps.length) out.push({ name: lineName, episodes: eps });
  });
  return out;
}

function parseItem(raw, source) {
  const name = String(str(raw.vod_name)).trim();
  if (!name) return null;
  return {
    sourceId: source.id,
    sourceName: source.name,
    vodId: str(raw.vod_id),
    name,
    year: str(raw.vod_year),
    pic: str(raw.vod_pic),
    lines: parseLines(str(raw.vod_play_from), str(raw.vod_play_url)),
  };
}

function parseList(obj, source) {
  let rows = null;
  if (Array.isArray(obj)) rows = obj;
  else if (obj && typeof obj === 'object') {
    if (Array.isArray(obj.list)) rows = obj.list;
    else if (obj.data && Array.isArray(obj.data.list)) rows = obj.data.list;
  }
  if (!rows) throw new Error('decoding');
  return rows.map((r) => parseItem(r, source)).filter(Boolean);
}

// 与 VodClient.makeURL 同规则的镜像（只验参数拼装，不做真实请求）
function makeURL(base, params) {
  let u;
  try { u = new URL(base); } catch { return null; }
  if (!/^https?:$/.test(u.protocol) || !u.hostname) return null;
  for (const [k, v] of Object.entries(params)) u.searchParams.set(k, v);
  return u.toString();
}

const SOURCE = { id: 'fake-a', name: '假源 A' };

say('');
say('点播解析：多源 $$$ / 多集 #');
const multi = {
  code: 1,
  list: [{
    vod_id: 101,
    vod_name: '测试影片 A',
    vod_year: '2025',
    vod_pic: 'https://img.example.test/a.jpg',
    vod_play_from: '线路一$$$线路二',
    vod_play_url: '第1集$https://cdn.example.test/a/1.m3u8#第2集$https://cdn.example.test/a/2.m3u8'
      + '$$$正片$https://cdn.example.test/b.mp4',
  }],
};
const rows = parseList(multi, SOURCE);
check('返回 1 条条目', rows.length === 1);
check('解析出 2 条线路', rows[0].lines.length === 2, JSON.stringify(rows[0].lines.map((l) => l.name)));
check('线路一 2 集', rows[0].lines[0].episodes.length === 2);
check('线路名一一对应', rows[0].lines[0].name === '线路一' && rows[0].lines[1].name === '线路二');
check('集名与地址正确', rows[0].lines[0].episodes[1].name === '第2集'
  && rows[0].lines[0].episodes[1].url === 'https://cdn.example.test/a/2.m3u8');

say('');
say('点播解析：集名含 $ 的边界');
const dollar = parseList({ list: [{
  vod_name: '测试影片 B',
  vod_play_from: '线路一',
  vod_play_url: '第1集$特别篇$https://cdn.example.test/x.m3u8',
}] }, SOURCE);
check('按最后一个 $ 切', dollar[0].lines[0].episodes[0].name === '第1集$特别篇');
check('URL 未被切坏', dollar[0].lines[0].episodes[0].url === 'https://cdn.example.test/x.m3u8');

say('');
say('点播解析：缺 play_url / 空结果 / 空集');
const missing = parseList({ list: [{ vod_name: '只有标题', vod_play_from: '线路一' }] }, SOURCE);
check('缺 vod_play_url → 无线路', missing[0].lines.length === 0);
const empty = parseList({ code: 1, list: [] }, SOURCE);
check('空 list → 空数组', empty.length === 0);
const blank = parseList({ list: [{
  vod_name: '空集', vod_play_from: '线路一', vod_play_url: '第1集$#第2集$',
}] }, SOURCE);
check('空地址的集被丢弃', blank[0].lines.length === 0);

say('');
say('点播解析：老式结构 / 缺 from');
const legacy = parseList({ data: { list: [{
  vod_id: '9', vod_name: '老接口片', vod_play_from: '', vod_play_url: '正片$https://cdn.example.test/old.mp4',
}] } }, SOURCE);
check('data.list 能解析', legacy.length === 1 && legacy[0].vodId === '9');
check('缺 from → 线路1', legacy[0].lines[0].name === '线路1');
const topArray = parseList([{ vod_name: '顶层数组', vod_play_url: '正片$https://cdn.example.test/t.mp4' }], SOURCE);
check('顶层数组也能解析', topArray.length === 1 && topArray[0].lines[0].episodes.length === 1);

say('');
say('请求拼装（假域名）');
const u1 = makeURL('https://vod-a.example.test/api.php/provide/vod/', {
  ac: 'detail', wd: '蜘蛛侠', pg: '1', at: 'json',
});
check('参数齐全且片名被编码', !!u1 && u1.includes('ac=detail') && u1.includes('wd=%E8%9C%98%E8%9B%9B%E4%BE%A0')
  && u1.includes('at=json') && u1.includes('pg=1'));
const u2 = makeURL('https://vod-b.example.test/apijson.php?token=fake', {
  ac: 'detail', ids: '101', at: 'json',
});
check('保留基地址已有参数', !!u2 && u2.includes('token=fake') && u2.includes('ids=101'));
check('非 http(s) 地址拒绝', makeURL('ftp://vod.example.test/api', { ac: 'detail' }) === null);
check('缺域名拒绝', makeURL('https://', { ac: 'detail' }) === null);

say('');
if (bad) {
  say(`✗ 点播解析自测失败：${bad} 项`);
  process.exit(1);
}
say('✓ 点播解析自测通过（全部为假域名录制数据）');
