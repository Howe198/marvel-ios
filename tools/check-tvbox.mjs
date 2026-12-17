/* TVBox 配置导入自测（下一波任务 1）。
 *
 * 本机没有 Swift 工具链，这里用与 MarvelChecklist/VodTVBox.swift **同一套规则**
 * 跑假数据，把分类、去重、相对路径与缺口计数钉住。
 * 全部是 example.test 假域名，不含任何真实源地址。
 *
 * 用法：node tools/check-tvbox.mjs
 */
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

// ---- 与 Swift VodTVBox 同规则的镜像 ----

function normalize(raw) {
  const t = String(raw || '').trim();
  let u;
  try { u = new URL(t); } catch { return t.toLowerCase(); }
  let s = u.href;
  while (s.endsWith('/')) s = s.slice(0, -1);
  return s;
}

function isMacCMS(raw) {
  const s = String(raw || '').trim().toLowerCase();
  if (!s) return false;
  return s.includes('api.php')
    || s.includes('apijson.php')
    || s.includes('/api/maccms')
    || s.includes('provide/vod')
    || s.includes('/api/provide/');
}

function isJSEndpoint(raw) {
  const t = String(raw || '').trim();
  if (!t) return false;
  const path = t.split('?')[0].split('#')[0];
  return path.toLowerCase().endsWith('.js');
}

function resolve(raw, base) {
  const t = String(raw || '').trim();
  if (!t) return null;
  try {
    const abs = new URL(t);
    if ((abs.protocol === 'http:' || abs.protocol === 'https:') && abs.hostname) return abs.href;
  } catch {}
  if (!base) return null;
  try {
    const u = new URL(t, base);
    if ((u.protocol === 'http:' || u.protocol === 'https:') && u.hostname) return u.href;
  } catch {}
  return null;
}

function parse(text, base, existing) {
  const out = {
    maccms: [], js: [], skippedJar: 0, skippedLive: 0, skippedParse: 0,
    skippedOther: 0, skippedDuplicate: 0, skippedRelative: 0,
    error: null, gaps: [],
  };
  const body = String(text || '').trim();
  if (!body) { out.error = '配置是空的'; return out; }
  let root;
  try { root = JSON.parse(body); } catch { out.error = 'JSON 解析失败'; return out; }
  if (!root || !Array.isArray(root.sites)) { out.error = '配置里没有 sites 数组'; return out; }

  out.skippedLive = Array.isArray(root.lives) ? root.lives.length : 0;
  out.skippedParse = Array.isArray(root.parses) ? root.parses.length : 0;

  const seenBase = new Set((existing || []).filter(s => (s.kind || 'maccms') === 'maccms')
    .map(s => normalize(s.base)));
  // M2：已存在的 JS 源交给 upsertJS 刷新，这里只做配置内部去重。
  const seenRule = new Set();

  for (const site of root.sites) {
    const type = Number(site.type);
    const api = String(site.api ?? '').trim();
    const ext = String(site.ext ?? '').trim();
    const jar = String(site.jar ?? '').trim();
    const rawName = String(site.name ?? '').trim();

    if (api.toLowerCase().startsWith('csp_') || api.toLowerCase().endsWith('.jar') || jar) {
      out.skippedJar++;
      continue;
    }

    if (type === 1) {
      if (!isMacCMS(api)) { out.skippedOther++; continue; }
      const key = normalize(api);
      if (seenBase.has(key)) { out.skippedDuplicate++; continue; }
      seenBase.add(key);
      out.maccms.push({ name: rawName || api, base: api });
      continue;
    }

    if (type === 3) {
      let ruleRaw = '';
      let engineRaw = null;
      if (isJSEndpoint(ext)) {
        ruleRaw = ext;
        engineRaw = api || null;
      } else if (isJSEndpoint(api)) {
        ruleRaw = api;
      } else {
        out.skippedOther++;
        continue;
      }
      const rule = resolve(ruleRaw, base);
      if (!rule) { out.skippedRelative++; continue; }
      // M3：ext 是有效 .js 时，api（引擎）不是 URL 不能阻断导入；引擎只记录展示。
      let engine = null;
      if (engineRaw) engine = resolve(engineRaw, base);
      const key = normalize(rule);
      if (seenRule.has(key)) { out.skippedDuplicate++; continue; }
      seenRule.add(key);
      out.js.push({ name: rawName || 'JS 源', rule, engine });
      continue;
    }

    out.skippedOther++;
  }

  if (out.maccms.length === 0) out.gaps.push('没有解析出 type=1 的 MacCMS 站点');
  if (out.js.length === 0) out.gaps.push('没有解析出 type=3 的 .js 规则站点');
  if (out.skippedJar === 0) out.gaps.push('配置里没有 csp_ / JAR 站点');
  if (out.skippedLive === 0) out.gaps.push('配置里没有直播源（lives）');
  if (out.skippedParse === 0) out.gaps.push('配置里没有解析接口（parses）');
  if (out.maccms.length === 0 && out.js.length === 0 && !out.error) {
    out.error = '没有解析出可导入的源（MacCMS 或 .js 规则）';
  }
  return out;
}

// ---- 假数据 ----

const config = {
  lives: [{ name: 'live-a' }, { name: 'live-b' }],
  parses: [{ name: 'parse-a', type: 0 }],
  sites: [
    { name: 'A', type: 1, api: 'https://a.example.test/api.php/provide/vod' },
    { name: 'B', type: 1, api: 'https://b.example.test/api/maccms' },
    { name: 'C', type: 1, api: 'https://c.example.test/not-maccms' },
    { name: 'D', type: 3, api: './js/d.js' },
    { name: 'E', type: 3, api: './engine/drpy2.min.js', ext: 'https://e.example.test/rules/e.js' },
    { name: 'F', type: 3, api: 'csp_XBPQ', ext: { url: 'https://f.example.test' } },
    { name: 'G', type: 3, api: 'https://g.example.test/spider.jar' },
    { name: 'H', type: 3, api: './py/h.py' },
    { name: 'I', type: 0, api: 'https://i.example.test/api.php/provide/vod/at/xml/' },
    { name: 'A2', type: 1, api: 'https://a.example.test/api.php/provide/vod/' },
    { name: 'J', type: 3, ext: './rules/j.js' },
  ],
};
const base = 'https://cfg.example.test/path/jsm.json';
const existing = [{ kind: 'maccms', base: 'https://a.example.test/api.php/provide/vod' }];

say('TVBox 配置解析（链接方式）');
const o = parse(JSON.stringify(config), base, existing);
check('MacCMS 新增 1 个（B）', o.maccms.length === 1 && o.maccms[0].name === 'B');
check('JS 规则 3 个（D/E/J）', o.js.length === 3);
check('相对路径按配置链接还原', ['D', 'J'].every(n => {
  const j = o.js.find(x => x.name === n);
  return j && j.rule.startsWith('https://cfg.example.test/path/');
}));
check('E 保留 engine', (o.js.find(j => j.name === 'E') || {}).engine === 'https://cfg.example.test/path/engine/drpy2.min.js');
check('JAR 跳过 2 个（csp_ / .jar）', o.skippedJar === 2);
check('直播跳过 2 个', o.skippedLive === 2);
check('解析跳过 1 个', o.skippedParse === 1);
check('其他跳过 3 个（C/H/I）', o.skippedOther === 3);
check('重复跳过 2 个（A/A2 与已有源重复）', o.skippedDuplicate === 2);
check('相对路径跳过 0 个', o.skippedRelative === 0);
check('无缺口', o.gaps.length === 0, JSON.stringify(o.gaps));

say('\nTVBox 配置解析（粘贴方式，无配置链接）');
const p = parse(JSON.stringify(config), null, existing);
check('相对路径只跳过 2 个（D/J 的规则；E 的 engine 不再阻断）', p.skippedRelative === 2);
check('E 仍导入且 engine=null', p.js.length === 1 && p.js[0].name === 'E' && p.js[0].engine === null);
check('E 的规则地址是绝对 URL', p.js[0].rule === 'https://e.example.test/rules/e.js');

say('\n缺口记录');
const tiny = parse(JSON.stringify({ sites: [{ name: 'only', type: 1, api: 'https://only.example.test/api.php/provide/vod' }] }), null, []);
check('缺直播/解析/JAR/JS 都记录', tiny.gaps.length === 4, JSON.stringify(tiny.gaps));
check('MacCMS 仍导入 1 个', tiny.maccms.length === 1);

say('');
if (bad) {
  say(`✗ ${bad} 项不通过`);
  process.exit(1);
}
say('ALL PASS');
