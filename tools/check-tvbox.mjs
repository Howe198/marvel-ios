/* TVBox 配置导入自测（下一波任务 1 / 2026-12-18 搜源修复）。
 *
 * 本机没有 Swift 工具链，这里用与 MarvelChecklist/VodTVBox.swift **同一套规则**
 * 跑合成夹具 tools/fixtures/tvbox-synthetic-2026-12-18.json，把分类、去重、
 * 相对路径、明文规则与缺口计数钉住。夹具全部是 example.test 假域名，
 * 不含任何真实源地址 / 配置链接 / 订阅链接。
 *
 * 用法：node tools/check-tvbox.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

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

// 修复三：配置 / 规则 / 页面链接不是 MacCMS 接口
function isLinkLike(raw) {
  const t = String(raw || '').trim();
  if (!t) return false;
  let u;
  try { u = new URL(t); } catch { return false; }
  const host = String(u.hostname || '').toLowerCase();
  const hosts = [
    'github.com', 'raw.githubusercontent.com', 'gist.github.com',
    'gist.githubusercontent.com', 'gitlab.com', 'gitee.com',
    'jsdelivr.net', 'fastly.jsdelivr.net',
  ];
  if (hosts.includes(host) || hosts.some((h) => host.endsWith('.' + h))) return true;
  const p = String(u.pathname || '').toLowerCase();
  return p.endsWith('.json') || p.endsWith('.js');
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
    skippedOther: 0, skippedLink: 0, skippedInsecureRule: 0, skippedNonJS: 0,
    skippedDuplicate: 0, skippedRelative: 0, error: null, gaps: [],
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
      // 修复三：先排除配置 / 规则 / 页面链接
      if (isLinkLike(api)) { out.skippedLink++; continue; }
      if (!isMacCMS(api)) { out.skippedOther++; continue; }
      const key = normalize(api);
      if (seenBase.has(key)) { out.skippedDuplicate++; continue; }
      seenBase.add(key);
      out.maccms.push({ name: rawName || api, base: api });
      continue;
    }

    if (type === 3) {
      // 修复一：type=3 只有 ext 是规则地址；api 是引擎，只记录不执行。
      let engineRaw = null;
      if (!isJSEndpoint(ext)) {
        out.skippedNonJS++;
        continue;
      }
      engineRaw = api || null;
      const rule = resolve(ext, base);
      if (!rule) { out.skippedRelative++; continue; }
      // 修复一：规则文件下载只走 HTTPS
      if (!rule.startsWith('https://')) { out.skippedInsecureRule++; continue; }
      const engine = engineRaw ? resolve(engineRaw, base) : null;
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

// ---- 合成夹具（example.test，假数据） ----

const fixturePath = path.join(process.cwd(), 'tools/fixtures/tvbox-synthetic-2026-12-18.json');
const fixtureText = fs.readFileSync(fixturePath, 'utf8');
const fixture = JSON.parse(fixtureText);
const fakeHosts = ['example.test', 'github.com', 'raw.githubusercontent.com'];
check('夹具里没有真实源域名（只允许 example.test / github 假链接）',
  fixture.sites.every((s) => {
    const api = String(s.api || '').trim();
    if (!api || api.startsWith('./') || api.startsWith('csp_')) return true;
    const host = new URL(api).hostname;
    return fakeHosts.some((h) => host === h || host.endsWith('.' + h));
  }));

const base = 'https://cfg.example.test/path/jsm.json';
const existing = [{ kind: 'maccms', base: 'https://api-a.example.test/api.php/provide/vod' }];

say('TVBox 合成夹具（链接方式）');
const o = parse(fixtureText, base, existing);
check('MacCMS 新增 1 个（M2-http；M1 与已有源重复）',
  o.maccms.length === 1 && o.maccms[0].name === 'M2-http', JSON.stringify(o.maccms));
check('明文 http 的 type=1 源照常导入（修复二口径）',
  o.maccms[0].base.startsWith('http://'));
check('JS 规则 2 个（J1 相对 + J2 绝对）', o.js.length === 2);
check('J1 相对规则按配置链接还原成 https',
  (o.js.find(j => j.name === 'J1-relative-rule') || {}).rule
    === 'https://cfg.example.test/path/rules/j1.js');
check('J2 保留 engine（api 只当引擎记录）',
  (o.js.find(j => j.name === 'J2-absolute-rule') || {}).engine
    === 'https://cfg.example.test/path/engine/drpy2.min.js');
check('J3 明文 http 规则跳过并计数', o.skippedInsecureRule === 1);
check('JAR 跳过 2 个（csp_ / .jar）', o.skippedJar === 2);
check('配置 / 规则 / 页面链接跳过 3 个（raw .json / github / type=1 .js）',
  o.skippedLink === 3, `skippedLink=${o.skippedLink}`);
check('非 .js 规则（.py）跳过 1 个', o.skippedNonJS === 1);
check('其他跳过 0 个', o.skippedOther === 0);
check('重复跳过 2 个（M1-https 与 M1-duplicate 都和已有源重复）', o.skippedDuplicate === 2);
check('相对路径跳过 0 个', o.skippedRelative === 0);
check('直播跳过 2 个', o.skippedLive === 2);
check('解析跳过 1 个', o.skippedParse === 1);
check('无缺口', o.gaps.length === 0, JSON.stringify(o.gaps));

say('\nTVBox 合成夹具（粘贴方式，无配置链接）');
const p = parse(fixtureText, null, existing);
check('J1 相对路径无法还原 → 跳过 1 个', p.skippedRelative === 1);
check('JS 只剩绝对地址的 J2', p.js.length === 1 && p.js[0].name === 'J2-absolute-rule');
check('J2 规则仍是 https 绝对地址', p.js[0].rule === 'https://rules.example.test/j2.js');

say('\n缺口记录');
const tiny = parse(JSON.stringify({ sites: [{ name: 'only', type: 1, api: 'https://only.example.test/api.php/provide/vod' }] }), null, []);
check('缺直播/解析/JAR/JS 都记录', tiny.gaps.length === 4, JSON.stringify(tiny.gaps));
check('MacCMS 仍导入 1 个', tiny.maccms.length === 1);

say('\n链接识别（修复三）');
check('github.com 页面判为链接', isLinkLike('https://github.com/fake/repo'));
check('raw.githubusercontent.com 判为链接', isLinkLike('https://raw.githubusercontent.com/fake/repo/main/x.json'));
check('普通 MacCMS 接口不判为链接', !isLinkLike('https://api.example.test/api.php/provide/vod'));
check('.json 结尾判为链接', isLinkLike('https://cdn.example.test/config.json'));

say('');
if (bad) {
  say(`✗ ${bad} 项不通过`);
  process.exit(1);
}
say('ALL PASS');
