/* 点播源订阅同步自测（p13）。
 *
 * 本机没有 Swift 工具链，CI 只编 Swift、不跑 XCTest；这里用与
 * MarvelChecklist/VodClient.swift（VodSource / VodSourceStore / VodSubscriptionStore）
 * **同一套规则**跑假数据，把向后兼容、合并四类、幂等与失败护栏钉住。
 * 全部是 example.test 假域名，不含任何真实源地址。
 *
 * 用法：node tools/check-vod-subscription.mjs
 */
let bad = 0;
let passed = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (ok) passed++; else bad++;
};

// ---- 与 Swift VodImport / VodSourceStore 同规则的镜像 ----

function normalize(raw) {
  const t = String(raw || '').trim();
  let u;
  try { u = new URL(t); } catch { return t.toLowerCase(); }
  let s = u.href;
  while (s.endsWith('/')) s = s.slice(0, -1);
  return s;
}

function isValid(raw) {
  const t = String(raw || '').trim();
  let u;
  try { u = new URL(t); } catch { return false; }
  return (u.protocol === 'http:' || u.protocol === 'https:') && !!u.hostname;
}

/** 模拟 Swift 的 decodeIfPresent + 缺省值：旧 JSON 只有五个字段也要能解出来。 */
function decodeLegacy(o) {
  return {
    id: o.id,
    name: o.name,
    base: o.base,
    status: o.status ?? 'unknown',
    checkedAt: o.checkedAt ?? null,
    origin: o.origin ?? 'manual',
    channel: o.channel ?? 'regular',
    isEnabled: o.isEnabled !== undefined ? o.isEnabled : true,
    disabledReason: o.disabledReason ?? null,
  };
}

function parseManifest(body) {
  const out = { entries: [], error: null };
  const t = String(body || '').trim();
  if (!t) { out.error = '清单是空的'; return out; }
  let obj;
  try { obj = JSON.parse(t); } catch { out.error = 'JSON 解析失败'; return out; }
  if (!Array.isArray(obj)) { out.error = 'JSON 顶层不是数组'; return out; }

  const seen = new Set();
  for (const el of obj) {
    const url = typeof el === 'string' ? el : String(el?.url ?? el?.base ?? '').trim();
    const name = typeof el === 'string' ? '' : String(el?.name ?? '').trim();
    if (!isValid(url)) continue;
    const k = normalize(url);
    if (seen.has(k)) continue;
    seen.add(k);
    out.entries.push({ name: name || new URL(url).hostname, base: url });
  }
  if (!out.entries.length) out.error = '没有解析出可用的源（只接受 http/https 地址）';
  return out;
}

/** 合并规则（必须幂等）：只增、只停用，手动源永远不动。 */
function merge(sources, entries) {
  const merged = sources.map((s) => ({ ...s }));
  const indexByKey = new Map();
  merged.forEach((s, i) => {
    const k = normalize(s.base);
    if (!indexByKey.has(k)) indexByKey.set(k, i);
  });

  const seen = new Set();
  for (const e of entries) {
    const k = normalize(e.base);
    seen.add(k);
    if (indexByKey.has(k)) {
      const s = merged[indexByKey.get(k)];
      // 双渠道：订阅命中的源一律归「常规」（含 TVBox 渠道导入过的同地址源），只改渠道。
      s.channel = 'regular';
      if (s.origin !== 'subscription') continue; // 手动源其余字段完全不动
      s.name = e.name;                            // 订阅源名称以清单为准
      if (!s.isEnabled || s.disabledReason != null) {
        s.isEnabled = true;
        s.disabledReason = null;
      }
    } else {
      merged.push({
        id: 'sub-' + k, name: e.name, base: e.base, status: 'unknown',
        checkedAt: null, origin: 'subscription', channel: 'regular',
        isEnabled: true, disabledReason: null,
      });
      indexByKey.set(k, merged.length - 1);
    }
  }

  for (const s of merged) {
    if (s.origin !== 'subscription') continue;
    const k = normalize(s.base);
    if (!seen.has(k) && s.isEnabled) {
      s.isEnabled = false;
      s.disabledReason = '清单已移除';
    }
  }
  return merged;
}

/** 转为手动源：origin 改 manual；被「清单已移除」停用的同时恢复启用。 */
function convertToManual(sources, id) {
    const next = sources.map((s) => ({ ...s }));
    const s = next.find((x) => x.id === id);
    if (!s || s.origin !== 'subscription') return next;
    s.origin = 'manual';
    if (s.disabledReason === '清单已移除') {
        s.isEnabled = true;
        s.disabledReason = null;
    }
    return next;
}

/** 模拟一次同步：返回新的 sources / settings；失败时 sources 必须原样返回。 */
function syncOnce({ status, body, sources, settings }) {
  if (status === 304) {
    return { sources, settings: { ...settings, lastSyncedAt: 1, lastError: null }, error: null };
  }
  if (status < 200 || status >= 300) {
    return { sources, settings: { ...settings, lastError: `HTTP ${status}` }, error: `HTTP ${status}` };
  }
  const parsed = parseManifest(body);
  if (parsed.error) {
    return { sources, settings: { ...settings, lastError: parsed.error }, error: parsed.error };
  }
  if (parsed.entries.length > 200) {
    const e = '清单超过 200 条，按异常处理';
    return { sources, settings: { ...settings, lastError: e }, error: e };
  }
  return {
    sources: merge(sources, parsed.entries),
    settings: { ...settings, lastSyncedAt: 1, lastError: null },
    error: null,
  };
}

const sub = (name, base, extra = {}) => ({
  id: 'id-' + base, name, base, status: 'ok', checkedAt: 100,
  origin: 'subscription', channel: 'regular', isEnabled: true, disabledReason: null, ...extra,
});
const manual = (name, base, extra = {}) => ({
  id: 'id-' + base, name, base, status: 'ok', checkedAt: 200,
  origin: 'manual', channel: 'regular', isEnabled: true, disabledReason: null, ...extra,
});
const entry = (name, base) => ({ name, base });
const settings = { url: 'https://list.example.test/sources.json', etag: 'W/"1"', lastModified: 'x', lastSyncedAt: null, lastError: null };

// ---- 用例 ----

say('旧格式向后兼容');
{
  const old = decodeLegacy({
    id: 'old-1', name: '旧源', base: 'https://old.example.test/api.php/provide/vod',
    status: 'ok', checkedAt: 9,
  });
  check('旧 JSON 能解出', old.name === '旧源' && old.status === 'ok');
  check('origin 缺省为 manual', old.origin === 'manual', old.origin);
  check('channel 缺省为 regular（旧源归常规，不猜不删）', old.channel === 'regular', old.channel);
  check('isEnabled 缺省为 true', old.isEnabled === true);
  check('disabledReason 缺省为 nil', old.disabledReason === null);
}

say('渠道迁移：订阅命中的源归常规');
{
  // 之前由 TVBox 配置导入、同地址的源（origin 仍可能是 manual）
  const tvbox = manual('TVBox 源', 'https://tv.example.test/api.php/provide/vod',
    { channel: 'tvbox' });
  const untouched = manual('另一个 TVBox 源', 'https://tv2.example.test/api.php/provide/vod',
    { channel: 'tvbox' });
  const merged = merge([tvbox, untouched], [
    entry('清单里的名字', 'https://tv.example.test/api.php/provide/vod'),
    entry('新增源', 'https://n1.example.test/api.php/provide/vod'),
  ]);
  const hit = merged.find((s) => normalize(s.base) === normalize(tvbox.base));
  check('命中清单 → 渠道变常规', hit && hit.channel === 'regular', hit && hit.channel);
  check('手动源名称不被清单改名', hit && hit.name === 'TVBox 源', hit && hit.name);
  check('手动源 origin 不变', hit && hit.origin === 'manual');
  const other = merged.find((s) => normalize(s.base) === normalize(untouched.base));
  check('清单没命中的 TVBox 源保持 TVBox', other && other.channel === 'tvbox', other && other.channel);
  check('新增订阅源渠道是常规', merged.find((s) => normalize(s.base) === normalize('https://n1.example.test/api.php/provide/vod'))?.channel === 'regular');
}

say('合并四类');
{
  const m = manual('手动源', 'https://m.example.test/api.php/provide/vod');
  const s1 = sub('旧名字', 'https://s1.example.test/api.php/provide/vod',
    { isEnabled: false, disabledReason: '清单已移除', checkedAt: 222 });
  const s2 = sub('要移除', 'https://s2.example.test/api.php/provide/vod', { checkedAt: 333 });

  const merged = merge([m, s1, s2], [
    entry('新名字', 'https://s1.example.test/api.php/provide/vod'),
    entry('新增源', 'https://n1.example.test/api.php/provide/vod'),
    entry('手动源被改名', 'https://m.example.test/api.php/provide/vod'),
  ]);

  const byBase = (u) => merged.find((s) => normalize(s.base) === normalize(u));
  const a = byBase('https://n1.example.test/api.php/provide/vod');
  check('清单有、本机无 → 新增订阅源', !!a && a.origin === 'subscription');
  check('新增源状态未检测、启用', a && a.status === 'unknown' && a.isEnabled === true);

  const b = byBase('https://s1.example.test/api.php/provide/vod');
  check('订阅源名称以清单为准', b && b.name === '新名字', b && b.name);
  check('订阅源恢复启用、清空原因', b && b.isEnabled === true && b.disabledReason == null);
  check('恢复启用不动 status / checkedAt', b && b.status === 'ok' && b.checkedAt === 222);

  const c = byBase('https://m.example.test/api.php/provide/vod');
  check('手动源不被覆盖', c && c.name === '手动源' && c.origin === 'manual');
  check('手动源启用与状态不变', c && c.isEnabled === true && c.status === 'ok' && c.checkedAt === 200);

  const d = byBase('https://s2.example.test/api.php/provide/vod');
  check('清单移出 → 停用不删', !!d, d && d.name);
  check('停用原因写「清单已移除」', d && d.isEnabled === false && d.disabledReason === '清单已移除');
  check('停用不动 status', d && d.status === 'ok' && d.checkedAt === 333);
}

say('幂等');
{
  const sources = [
    manual('手动源', 'https://m.example.test/api.php/provide/vod'),
    sub('旧名字', 'https://s1.example.test/api.php/provide/vod', { isEnabled: false, disabledReason: '清单已移除' }),
  ];
  const manifest = JSON.stringify([
    entry('新名字', 'https://s1.example.test/api.php/provide/vod'),
    entry('新增源', 'https://n1.example.test/api.php/provide/vod'),
  ]);
  const first = syncOnce({ status: 200, body: manifest, sources, settings });
  const second = syncOnce({ status: 200, body: manifest, sources: first.sources, settings: first.settings });
  check('连跑两次结果完全一致', JSON.stringify(first.sources) === JSON.stringify(second.sources));
  check('第二次没有新增', second.sources.length === first.sources.length);
}

say('转为手动源');
{
    const s1 = sub('订阅源', 'https://s1.example.test/api.php/provide/vod',
        { isEnabled: false, disabledReason: '清单已移除', checkedAt: 444 });
    const before = [s1];
    const after = convertToManual(before, s1.id);
    check('转为手动源：origin 变成 manual', after[0].origin === 'manual');
    check('转为手动源：被停用的同时恢复启用、清空原因',
        after[0].isEnabled === true && after[0].disabledReason === null);
    check('转为手动源：name / base / status / checkedAt 不动',
        after[0].name === s1.name && after[0].base === s1.base
        && after[0].status === s1.status && after[0].checkedAt === s1.checkedAt);
    check('转为手动源：不改写原数组（写盘前快照仍可回滚）',
        s1.origin === 'subscription' && s1.isEnabled === false);

    // 清单里仍然没有它 → 旧逻辑会再次停用，转为手动后必须留得住
    const gone = JSON.stringify([entry('别的源', 'https://other.example.test/api.php/provide/vod')]);
    const r1 = syncOnce({ status: 200, body: gone, sources: after, settings });
    const kept = r1.sources.find((s) => normalize(s.base) === normalize(s1.base));
    check('转为手动后再次同步（清单里没有它）→ 保持启用', kept && kept.isEnabled === true);
    check('转为手动后再次同步 → 名称与状态不变',
        kept && kept.name === s1.name && kept.status === s1.status && kept.checkedAt === s1.checkedAt);
    check('转为手动后不因「清单已移除」被停用', kept && kept.disabledReason === null);

    // 清单里它的名字改了 → 手动源名称不被改
    const renamed = JSON.stringify([entry('改名后的源', s1.base)]);
    const r2 = syncOnce({ status: 200, body: renamed, sources: after, settings });
    const kept2 = r2.sources.find((s) => normalize(s.base) === normalize(s1.base));
    check('转为手动后清单改名 → 名称不被改', kept2 && kept2.name === s1.name, kept2 && kept2.name);
}

say('失败护栏：一个源都不许动');
{
  const sources = [
    manual('手动源', 'https://m.example.test/api.php/provide/vod'),
    sub('订阅源', 'https://s1.example.test/api.php/provide/vod'),
  ];
  const snapshot = JSON.stringify(sources);
  const cases = [
    ['HTTP 500', { status: 500, body: '' }],
    ['JSON 解析失败', { status: 200, body: '[{bad json' }],
    ['空数组', { status: 200, body: '[]' }],
    ['超过 200 条', {
      status: 200,
      body: JSON.stringify(Array.from({ length: 201 }, (_, i) =>
        entry(`批量${i}`, `https://b${i}.example.test/api.php/provide/vod`))),
    }],
  ];
  for (const [label, resp] of cases) {
    const r = syncOnce({ ...resp, sources, settings });
    check(`${label} → 记 lastError`, !!r.error && r.settings.lastError === r.error);
    check(`${label} → 源一个不变`, JSON.stringify(r.sources) === snapshot);
  }
}

say('ETag 304');
{
  const sources = [sub('订阅源', 'https://s1.example.test/api.php/provide/vod')];
  const r = syncOnce({ status: 304, body: '', sources, settings });
  check('304 不报错', r.error === null);
  check('304 不动任何源', JSON.stringify(r.sources) === JSON.stringify(sources));
  check('304 只更新 lastSyncedAt', r.settings.lastSyncedAt !== null);
  check('304 清掉旧 lastError', r.settings.lastError === null);
}

say('');
if (bad) { console.log(`✗ ${bad} 项不通过（通过 ${passed}）`); process.exit(1); }
console.log(`✓ 订阅同步规则全部通过（${passed} 项）`);