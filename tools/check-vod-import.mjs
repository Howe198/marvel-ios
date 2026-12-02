/* 点播源批量导入自测（第六批第 1 步）。
 *
 * 本机没有 Swift 工具链，CI 只编 Swift、不跑 XCTest；这里用与
 * MarvelChecklist/VodImport.swift **同一套规则**跑假数据，把格式与去重边界钉住。
 * 全部是 example.test 假域名，不含任何真实源地址。
 *
 * 用法：node tools/check-vod-import.mjs
 */
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

// ---- 与 Swift VodImport 同规则的镜像 ----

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

function splitLine(s) {
  for (const sep of ['|', '｜']) {
    const i = s.indexOf(sep);
    if (i >= 0) return [s.slice(0, i).trim(), s.slice(i + 1).trim()];
  }
  for (const sep of [',', '，']) {
    const i = s.indexOf(sep);
    if (i >= 0) {
      const left = s.slice(0, i).trim();
      const right = s.slice(i + 1).trim();
      if (isValid(right) || right.toLowerCase().startsWith('http')) return [left, right];
    }
  }
  return ['', s];
}

function defaultName(raw, url) {
  const n = String(raw || '').trim();
  if (n) return n;
  try { return new URL(url).hostname || '未命名源'; } catch { return '未命名源'; }
}

function parse(text, existing = []) {
  const out = { entries: [], skipped: 0, error: null };
  const body = String(text || '').trim();
  if (!body) { out.error = '清单是空的'; return out; }

  const seen = new Set(existing.map(normalize));
  let rows = [];

  if (body.startsWith('[')) {
    let obj;
    try { obj = JSON.parse(body); } catch { out.error = 'JSON 解析失败'; return out; }
    if (!Array.isArray(obj)) { out.error = 'JSON 顶层不是数组'; return out; }
    for (const el of obj) {
      if (typeof el === 'string') { rows.push(['', el]); continue; }
      if (!el || typeof el !== 'object') { out.skipped++; continue; }
      const url = String(el.url || el.base || '').trim();
      if (!url) { out.skipped++; continue; }
      rows.push([String(el.name || ''),
        String(el.url || el.base || '')]);
    }
  } else {
    for (const line of body.split(/\r?\n/)) {
      const s = line.trim();
      if (!s || s.startsWith('#')) continue;
      rows.push(splitLine(s));
    }
  }

  for (const [name, rawUrl] of rows) {
    const url = String(rawUrl || '').trim();
    if (!isValid(url)) { out.skipped++; continue; }
    const key = normalize(url);
    if (seen.has(key)) { out.skipped++; continue; }
    seen.add(key);
    out.entries.push({ name: defaultName(name, url), base: url });
  }

  if (!out.entries.length && !out.error) out.error = '没有解析出可用的源（只接受 http/https 地址）';
  return out;
}

// ---- 用例 ----

say('文本格式');
{
  const r = parse([
    '# 我的源清单',
    '',
    '源A | https://a.example.test/api.php/provide/vod/',
    '源B,https://b.example.test/apijson.php',
    'https://c.example.test/api.php/provide/vod/',
    '源D｜https://d.example.test/api.php/provide/vod/',
    '源E，https://e.example.test/api.php/provide/vod/',
  ].join('\n'));
  check('解析出 5 个', r.entries.length === 5, JSON.stringify(r.entries.length));
  check('竖线名称', r.entries[0].name === '源A' && r.entries[0].base.endsWith('vod/'));
  check('逗号名称', r.entries[1].name === '源B');
  check('只有地址→域名作名字', r.entries[2].name === 'c.example.test', r.entries[2].name);
  check('全角竖线', r.entries[3].name === '源D');
  check('全角逗号', r.entries[4].name === '源E');
  check('注释/空行不计数', r.skipped === 0, 'skipped=' + r.skipped);
}

say('非法与去重');
{
  const r = parse([
    'ftp://a.example.test/x',
    'www.a.example.test',
    'javascript:alert(1)',
    'HTTPS://A.Example.Test:443/api.php/provide/vod/',
    'https://a.example.test/api.php/provide/vod',
    'https://a.example.test/api.php/provide/vod/',
  ].join('\n'), ['https://a.example.test/api.php/provide/vod']);
  check('全部跳过', r.entries.length === 0, JSON.stringify(r.entries));
  check('跳过 6 条', r.skipped === 6, 'skipped=' + r.skipped);
  check('给明确错误', r.error && r.error.includes('没有解析出'), r.error || '');
}

say('清单内部去重（大小写 / 末尾斜杠）');
{
  const r = parse([
    'https://x.example.test/Vod/',
    'https://X.EXAMPLE.TEST/Vod',
    'https://y.example.test/vod/',
  ].join('\n'));
  check('同一地址只留一条', r.entries.length === 2, JSON.stringify(r.entries));
  check('跳掉 1 条', r.skipped === 1);
}

say('JSON 数组');
{
  const r = parse(JSON.stringify([
    { name: '甲', url: 'https://j1.example.test/api.php/provide/vod/' },
    { name: '乙', base: 'https://j2.example.test/apijson.php' },
    { url: 'https://j3.example.test/api.php/provide/vod/' },
    'https://j4.example.test/api.php/provide/vod/',
    { name: '坏', url: 'ftp://bad.example.test/' },
    { name: '没有地址' },
  ]));
  check('解析出 4 个', r.entries.length === 4, JSON.stringify(r.entries.map((e) => e.name)));
  check('base 字段兜底', r.entries[1].name === '乙');
  check('缺名字用域名', r.entries[2].name === 'j3.example.test', r.entries[2].name);
  check('字符串元素只当地址', r.entries[3].name === 'j4.example.test');
  check('跳过 2 条', r.skipped === 2, 'skipped=' + r.skipped);
}

say('整体失败');
{
  check('空文本', !!parse('   ').error);
  const bad = parse('[{bad json');
  check('JSON 坏了给错误', !!bad.error && bad.entries.length === 0, bad.error || '');
  check('JSON 顶层不是数组', !!parse('{"a":1}').error);
  const none = parse('随便一行文字\nhttp://');
  check('解析不出源时给错误', !!none.error && none.entries.length === 0);
}

say('');
if (bad) { console.log(`✗ ${bad} 项不通过`); process.exit(1); }
console.log('✓ 批量导入解析规则全部通过');