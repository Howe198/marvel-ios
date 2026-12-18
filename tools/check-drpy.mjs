/* drpy JS 规则引擎自检（PR-B）。
 *
 * 本机没有 Swift 工具链，所以这里守的是**可静态判定 + 可真跑的那部分**：
 *   A. vendor 文件与许可证：MIT、固定 commit、sha256 与锁定值一致；
 *   B. 生成文件形态：ESM 已改成全局脚本（无顶层 import/export），导出名齐全；
 *   C. 用 Node 的 vm 真跑一份**假规则**（example.test，不发任何真实请求）：
 *      能取到 rule 对象、init 后 home() 返回可解析 JSON、req 桩的返回形态是
 *      {content, headers, statusCode}（drpy2 的 request() 就读这几个字段）；
 *   D. Swift 侧结构检查：有 JSContext / 限时 / TTL 6h；没有把文件、UserDefaults、
 *      存档暴露给 JS；没有 dr_py / LGPL 字样；
 *   E. pbxproj 接线成对。
 *
 * 用法：node tools/check-drpy.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import vm from 'node:vm';
import crypto from 'node:crypto';

const root = process.cwd();
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  if (!ok) bad++;
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
};
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');
/* 只看代码：注释里提到 UserDefaults / FileManager 是在声明"不给这些能力"，不算违规 */
const codeOf = (src) => src
  .replace(/\/\*[\s\S]*?\*\//g, '')
  .replace(/^\s*\/\/.*$/gm, '');
const exists = (p) => fs.existsSync(path.join(root, p));
const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

const PINNED = {
  commit: 'b2e91c64b49f9db4e4210075ceec0c5a9d392c94',
  version: '3.9.52beta3',
};

say('');
say('A. vendor 文件与许可证');
const VENDOR = {
  'tools/drpy-vendor/drpy-core-lite.min.js':
    'e88c529cdfe280177216efb44b14a503e32319932333896f22fe59304cd88d8e',
  'tools/drpy-vendor/drpy2.min.js':
    '8b4568984b7e2e0b13d4fb181ac0d362226292c00b86136e8efd529b6fa3cb55',
};
for (const [file, hash] of Object.entries(VENDOR)) {
  check(`vendor 存在 ${file}`, exists(file));
  if (!exists(file)) continue;
  const actual = sha256(fs.readFileSync(path.join(root, file)));
  check(`${path.basename(file)} sha256 与锁定值一致`, actual === hash, actual.slice(0, 16) + '…');
}
const vendorLicense = exists('tools/drpy-vendor/LICENSE') ? read('tools/drpy-vendor/LICENSE') : '';
check('vendor/LICENSE 是 MIT 全文', /MIT License/.test(vendorLicense) && /hjdhnx/.test(vendorLicense));

const LICENSE_OUT = 'MarvelChecklist/Drpy/LICENSE-drpy-webpack.txt';
check('生成许可证存在', exists(LICENSE_OUT));
if (exists(LICENSE_OUT)) {
  const lic = read(LICENSE_OUT);
  check('许可证含 MIT 全文', /MIT License/.test(lic) && /WITHOUT WARRANTY OF ANY KIND/.test(lic));
  check('许可证含来源仓库', lic.includes('https://github.com/hjdhnx/drpy-webpack'));
  check('许可证含 pinned commit', lic.includes(PINNED.commit));
  check('许可证含版本号', lic.includes(PINNED.version));
  check('许可证说明只做 ESM → 全局改写', /ESM/.test(lic));
}

say('');
say('B. 生成文件形态（ESM → 全局脚本）');
const GEN = {
  core: 'MarvelChecklist/Drpy/drpy-core-lite.global.js',
  host: 'MarvelChecklist/Drpy/drpy-host.global.js',
  drpy2: 'MarvelChecklist/Drpy/drpy2.global.js',
};
for (const [k, file] of Object.entries(GEN)) check(`${k} 生成文件存在`, exists(file));
const coreOut = exists(GEN.core) ? read(GEN.core) : '';
const hostOut = exists(GEN.host) ? read(GEN.host) : '';
const drpy2Out = exists(GEN.drpy2) ? read(GEN.drpy2) : '';

const topImportExport = (src) => /^[ \t]*(import|export)[ \t{]/m.test(src);
check('core-lite 无顶层 import / export', !topImportExport(coreOut));
check('host 垫片无顶层 import / export', !topImportExport(hostOut));
check('drpy2 无顶层 import / export', !topImportExport(drpy2Out));
check('drpy2 里不再有 ESM 的 import 语句', !/from\s*"\.\.\/dist\/drpy-core-lite\.min\.js"/.test(drpy2Out));
check('core-lite 导出 cheerio', coreOut.includes('globalThis["cheerio"]=m;'));
check('core-lite 导出 模板', coreOut.includes('globalThis["模板"]=i;'));
check('core-lite 导出 CryptoJS / gbkTool / JSONPath 等', ['CryptoJS', 'gbkTool', 'JSONPath', 'pako', 'jinja']
  .every((n) => coreOut.includes(`globalThis["${n}"]=`)));
check('core-lite 的 Buffer 导出改成全局', coreOut.includes('globalThis["Buffer"]=o.Buffer;'));
/* core-lite 里内嵌着 buffer polyfill 的模块源码字符串（里面就有一句 export{Buffer};）。
 * 我们的改写只能动文件末尾，不能把字符串内容也改坏 —— 这里钉住它还在。 */
check('core-lite 内嵌模块字符串未被改坏（export{Buffer}; 仍在字符串里）', coreOut.includes("export{Buffer};'"));
check('drpy2 导出挂到 globalThis.__DRPY__', drpy2Out.includes('globalThis.__DRPY__={'));
for (const name of ['init', 'home', 'homeVod', 'category', 'detail', 'search', 'play']) {
  check(`__DRPY__ 里有 ${name}`, new RegExp(`${name}:${name}`).test(drpy2Out));
}
for (const [tag, src, file] of [['core-lite', coreOut, 'drpy-core-lite.min.js'], ['drpy2', drpy2Out, 'drpy2.min.js']]) {
  check(`${tag} 生成文件带来源/commit/版本/MIT 头注释`,
    src.includes('https://github.com/hjdhnx/drpy-webpack') &&
    src.includes(PINNED.commit) && src.includes(PINNED.version) &&
    src.includes('MIT') && src.includes('node tools/build-drpy-runtime.mjs') &&
    src.includes(file));
}
check('host 垫片头部说明它是本仓库自有代码', /本仓库自有代码/.test(hostOut));

say('');
say('C. Node vm 真跑一份假规则（example.test，不发真实请求）');
const FAKE_RULE = `
/* 假规则：全部 example.test，纯静态 JSON，不发网络请求 */
var rule = {
    title: '假JS源',
    host: 'https://js-fake.example.test',
    homeUrl: 'https://js-fake.example.test/',
    class_name: '电影&剧集',
    class_url: '1&2',
    url: 'https://js-fake.example.test/list/fyclass/fypage.html',
    searchUrl: 'https://js-fake.example.test/search?wd=**',
    推荐: 'js: VODS=[{vod_id:"rec-1",vod_name:"假推荐片"}]',
    一级: 'js: VODS=[{vod_id:"list-1",vod_name:"假列表片",vod_pic:"https://img.example.test/1.jpg",vod_remarks:"更新至2集"}]',
    二级: 'js: VOD={vod_name:"假列表片",vod_play_from:"线路一",vod_play_url:"正片$https://cdn.example.test/1.m3u8"}',
    搜索: 'js: VODS=[{vod_id:"s-1",vod_name:"假搜索片",vod_remarks:"全8集"}]'
};
`;

const reqCalls = [];
const logs = [];
const sandbox = {
  console: {
    log: (...a) => logs.push(a.join(' ')),
    warn: () => {},
    error: (...a) => logs.push('ERR ' + a.join(' ')),
  },
  // 与 Swift 侧同形的宿主 req：返回 {content, headers, statusCode}
  req: (url, opts) => {
    reqCalls.push({ url, opts });
    if (!url) return { content: '', headers: {}, statusCode: 0 };
    return {
      content: '<div class="list"><li><a class="link" href="/v/1.html">假条目</a></li></div>',
      headers: { 'content-type': 'text/html', 'set-cookie': 'a=b' },
      statusCode: 200,
    };
  },
  print: (...a) => logs.push(a.join(' ')),
  log: (...a) => logs.push(a.join(' ')),
  /* 故意不提供 setTimeout / setInterval：JavaScriptCore 没有事件循环，
   * 真实 App 里也没有这两个全局。自检必须和真机环境同形（M9）。 */
};
sandbox.globalThis = sandbox;
const ctx = vm.createContext(sandbox);
let loadError = null;
try {
  vm.runInContext(coreOut, ctx, { filename: 'drpy-core-lite.global.js' });
  vm.runInContext(hostOut, ctx, { filename: 'drpy-host.global.js' });
  vm.runInContext(drpy2Out, ctx, { filename: 'drpy2.global.js' });
} catch (e) {
  loadError = e;
}
check('三个全局脚本能在裸 JS 环境里按序装载（不需要 Node API）', loadError === null,
  loadError ? String(loadError.message) : '');
check('装载后有 globalThis.__DRPY__', typeof ctx.__DRPY__ === 'object');
check('装载后有 cheerio（jinja2 / jp）',
  !!ctx.cheerio && typeof ctx.cheerio.jinja2 === 'function' && typeof ctx.cheerio.jp === 'function');
check('装载后有 模板.getMubans', !!ctx['模板'] && typeof ctx['模板'].getMubans === 'function');
check('宿主垫片补上了 pdfh / pdfa / pd / joinUrl',
  ['pdfh', 'pdfa', 'pd', 'joinUrl'].every((n) => typeof ctx[n] === 'function'));

/* 修复一（2026-12-18）根因：drpy2.global.js 顶层有 `let rule = {}`，
 * 所以规则源码**不能**直接全局求值（会抛 Identifier 'rule' has already been declared）。
 * Swift 侧做法：先清空 rule，再在函数作用域执行规则源码，按「局部绑定 → globalThis.rule」取。
 * 这里用同一套取法跑假规则，把四种写法与「没有 rule」都钉住。 */
function resetRule() {
  vm.runInContext('try { rule = undefined; } catch (e) {}\n'
    + 'try { globalThis.rule = undefined; } catch (e) {}', ctx);
}
function extractRule(ruleText) {
  resetRule();
  const script = '(function(){\n' + ruleText
    + '\n;if (typeof rule !== "undefined" && rule !== null) return rule;\n'
    + 'var g = (typeof globalThis !== "undefined") ? globalThis : this;\n'
    + 'if (typeof g.rule !== "undefined" && g.rule !== null) return g.rule;\n'
    + 'return null;\n})()';
  return vm.runInContext(script, ctx, { filename: 'rule.js' });
}

// 回归证据：直接全局求值会和 drpy2 的 let rule 冲突
let globalVarError = null;
try {
  vm.runInContext(FAKE_RULE, ctx, { filename: 'rule-global.js' });
} catch (e) {
  globalVarError = e;
}
check('规则源码直接全局求值会和 drpy2 的 let rule 冲突（必须留在函数作用域）',
  !!globalVarError && /already been declared/.test(String(globalVarError.message)),
  globalVarError ? String(globalVarError.message) : '没有报错');

const ruleObj = extractRule(FAKE_RULE);
check('var rule = {...} 能取到 rule 对象（不再统一报「没有 rule」）',
  !!ruleObj && ruleObj.title === '假JS源');
check('规则对象里没有夹带宿主能力', !!ruleObj && !('require' in ruleObj) && !('fs' in ruleObj));
const gRule = extractRule('globalThis.rule = { title: "globalThis规则" };');
check('globalThis.rule = {...} 写法也能取到 rule 对象',
  !!gRule && gRule.title === 'globalThis规则');
const bareRule = extractRule('rule = { title: "裸赋值" };');
check('裸赋值 rule = {...} 也能取到 rule 对象',
  !!bareRule && bareRule.title === '裸赋值');
const noRule = extractRule('var notARule = 1;');
check('规则文件没有 rule 时返回 null（不会拿到上一次的旧规则）', noRule === null);
extractRule(FAKE_RULE);

let homeJSON = null;
let catJSON = null;
let searchJSON = null;
let detailJSON = null;
try {
  ctx.__DRPY__.init(ruleObj);
  homeJSON = ctx.__DRPY__.home();
  catJSON = ctx.__DRPY__.category('1', '1', '', '');
  searchJSON = ctx.__DRPY__.search('假片', false, 1);
  detailJSON = ctx.__DRPY__.detail('https://js-fake.example.test/detail/1.html');
} catch (e) {
  check('init + home/category/search/detail 能跑', false, String(e.message));
}
check('__DRPY__.init(规则对象) 接受 object 形态', homeJSON != null);
let homeObj = null;
try { homeObj = JSON.parse(homeJSON); } catch {}
check('home() 返回可解析 JSON', !!homeObj && Array.isArray(homeObj.class));
check('home() 的分类能被 VodParser.parseClasses 认出来（class/type_id/type_name）',
  !!homeObj && homeObj.class.length === 2 &&
  homeObj.class[0].type_id === '1' && homeObj.class[0].type_name === '电影');
let catObj = null;
try { catObj = JSON.parse(catJSON); } catch {}
check('category() 返回可解析 JSON 且 list 非空',
  !!catObj && Array.isArray(catObj.list) && catObj.list.length === 1 &&
  catObj.list[0].vod_name === '假列表片');
let searchObj = null;
try { searchObj = JSON.parse(searchJSON); } catch {}
check('search() 返回可解析 JSON 且带 vod_remarks',
  !!searchObj && Array.isArray(searchObj.list) && searchObj.list.length === 1 &&
  searchObj.list[0].vod_name === '假搜索片' && searchObj.list[0].vod_remarks === '全8集');
let detailObj = null;
try { detailObj = JSON.parse(detailJSON); } catch {}
check('detail() 返回 m3u8 直链（vod_play_from / vod_play_url）',
  !!detailObj && Array.isArray(detailObj.list) && detailObj.list.length === 1 &&
  String(detailObj.list[0].vod_play_url).includes('https://cdn.example.test/1.m3u8') &&
  detailObj.list[0].vod_play_from === '线路一');
let playObj = null;
try {
  playObj = JSON.parse(ctx.__DRPY__.play('线路一', 'https://cdn.example.test/1.m3u8', []));
} catch {}
check('play(flag, id, flags) 返回可解析 JSON 且带 url',
  !!playObj && typeof playObj.url === 'string' &&
  playObj.url.includes('https://cdn.example.test/1.m3u8'),
  playObj ? JSON.stringify(playObj) : '');

say('');
say('C2. 宿主 req 形态（drpy2 的 request() 读 res.content / res.headers）');
reqCalls.length = 0;
const probeShape = vm.runInContext(
  '(function(){ var r = req("https://html.example.test/list", {headers:{"Referer":"https://js-fake.example.test/"}});'
  + ' return [typeof r.content, typeof r.headers, typeof r.statusCode, r.statusCode]; })()', ctx);
check('req() 返回对象带 content / headers / statusCode',
  probeShape[0] === 'string' && probeShape[1] === 'object' && probeShape[2] === 'number' && probeShape[3] === 200,
  JSON.stringify(probeShape));

// 走 drpy2 的 request()（HTML 模式），确认它拿到的就是 req 的 content
reqCalls.length = 0;
let htmlRuleOut = '';
try {
  ctx.__DRPY__.init({
    title: '假HTML源',
    host: 'https://js-fake.example.test',
    homeUrl: 'https://js-fake.example.test/',
    一级: '.list&&li;.link&&Text;.link&&href;.link&&Text;.link&&href',
    url: 'https://js-fake.example.test/list/fyclass/fypage.html',
  });
  htmlRuleOut = ctx.__DRPY__.category('1', '1', '', '');
} catch (e) {
  htmlRuleOut = 'ERR ' + e.message;
}
check('HTML 选择器模式会真的走宿主 req()', reqCalls.length > 0, `调用 ${reqCalls.length} 次`);
check('req() 收到的 URL 是规则拼出来的列表页',
  reqCalls.length > 0 && String(reqCalls[0].url).startsWith('https://js-fake.example.test/list/1/1.html'),
  reqCalls.length ? String(reqCalls[0].url) : '');
let htmlObj = null;
try { htmlObj = JSON.parse(htmlRuleOut); } catch {}
check('选择器模式能从 HTML 里抽出条目（pdfh/pdfa/pd 生效）',
  !!htmlObj && Array.isArray(htmlObj.list) && htmlObj.list.length === 1 &&
  htmlObj.list[0].vod_name === '假条目');
check('宿主垫片的 pd 会把相对地址补成绝对地址',
  !!htmlObj && String(htmlObj.list[0].vod_id).startsWith('https://js-fake.example.test/'),
  htmlObj ? String(htmlObj.list[0].vod_id) : '');

say('');
say('C3. 选择器子代 / 后代区分（H6 对照测试）');
const SEL_HTML = '<div class="a"><span>直接</span><i><span>后代</span></i></div>';
const childCount = ctx.pdfa(SEL_HTML, '.a > span').length;
const childText = ctx.pdfh(SEL_HTML, '.a > span');
const descCount = ctx.pdfa(SEL_HTML, '.a span').length;
check('.a > span 只匹配直接子节点（H6 修复）', childCount === 1 && childText === '直接',
  `count=${childCount} text=${childText}`);
check('.a span 仍匹配全部后代', descCount === 2, `count=${descCount}`);
check('子代组合符前有空格也不会退化成后代（.a > span）',
  ctx.pdfa(SEL_HTML, '.a  >  span').length === 1);
check('选择器多段：.a > i > span', ctx.pdfh(SEL_HTML, '.a > i > span') === '后代');
check('宿主垫片只在 parseHTML 开头算一次 toLowerCase',
  /var lower = html\.toLowerCase\(\);/.test(hostOut) &&
  !/html\.toLowerCase\(\)\.indexOf/.test(hostOut));
check('descendants 用显式栈 + 限深/限节点（不再递归）',
  /var stack = \[\{ n: node, d: 0 \}\]/.test(hostOut) &&
  /MAX_DEPTH/.test(hostOut) && /MAX_NODES/.test(hostOut));
check('L4：不提供 setTimeout / setInterval（JSCore 无事件循环）',
  !/g\.setTimeout|g\.setInterval/.test(hostOut) &&
  !/setTimeout/.test(drpy2Out) && !/setInterval/.test(drpy2Out));
check('L4：drpy2 的 fetch(url) 映射到宿主 req',
  /g\.fetch = function \(url, opts\)/.test(hostOut) && /g\.req\(String\(url\)/.test(hostOut));

say('');
say('D. Swift 侧结构检查');
const ENGINE = 'MarvelChecklist/VodDrpyEngine.swift';
const CACHE = 'MarvelChecklist/VodJSRuleCache.swift';
const SOURCE = 'MarvelChecklist/VodJSSource.swift';
for (const f of [ENGINE, CACHE, SOURCE]) check(`文件存在 ${f}`, exists(f));
const engine = exists(ENGINE) ? read(ENGINE) : '';
const cache = exists(CACHE) ? read(CACHE) : '';
const source = exists(SOURCE) ? read(SOURCE) : '';

check('引擎用 JavaScriptCore（import + 可失败 JSContext 初始化）',
  /^import JavaScriptCore$/m.test(engine) && /guard let context = JSContext\(\)/.test(engine));
check('引擎挂 exceptionHandler', /exceptionHandler\s*=/.test(engine) && /context\.exception/.test(engine));
check('引擎有单次调用限时（默认 15s / 硬上限 20s）',
  /VodJSLimits\.callTimeout/.test(engine) && /VodJSLimits\.maxCallTimeout/.test(engine) &&
  /static let callTimeout: TimeInterval = 15/.test(source) &&
  /static let maxCallTimeout: TimeInterval = 20/.test(source));
check('引擎有超时后作废/重建 JSContext 的口径',
  /discard\(rt, sourceId:/.test(engine) && /作废/.test(engine));
check('规则缓存 TTL 6 小时常量',
  /static let ruleTTL: TimeInterval = 6 \* 3600/.test(source) && /VodJSLimits\.ruleTTL/.test(cache));
check('缓存目录只在 Caches 下', /cachesDirectory/.test(cache) && /drpy-rules/.test(cache));
check('缓存文件名用 sha256', /SHA256\.hash/.test(cache));
check('缓存有 stale 兜底标记', /stale/.test(cache) && /invalidate\(ruleURLs:/.test(cache));
check('引擎从 Bundle 的 Drpy/ 读引擎脚本',
  /Bundle\.main\.url\(forResource: name, withExtension: "js", subdirectory: "Drpy"\)/.test(engine));
const loadEngineBody = engine.slice(engine.indexOf('private func loadEngine'),
                                     engine.indexOf('/// 注入宿主能力'));
check('引擎脚本只从 Bundle 读（loadEngine 内没有任何网络调用）',
  /bundleScript\("drpy-core-lite.global"\)/.test(loadEngineBody) &&
  !/URLSession|session\.|dataTask/.test(loadEngineBody));
check('引擎的网络出口只有 VodHTTP.fetch（不再自己起 dataTask）',
  !/dataTask\(/.test(engine) && /VodHTTP\.fetch/.test(engine));

// 安全边界：只注入 __hostLog 与 req 两个宿主对象
const setObjectKeys = [...engine.matchAll(/setObject\([^,]+,\s*forKeyedSubscript:\s*"([^"]+)"/g)].map((m) => m[1]);
check('只给 JS 注入 __hostLog 与 req 两个宿主对象',
  setObjectKeys.length === 2 && setObjectKeys.includes('__hostLog') && setObjectKeys.includes('req'),
  JSON.stringify(setObjectKeys));
const engineCode = codeOf(engine);
check('引擎代码里没有 UserDefaults / FileManager / Archive 桥接',
  !/UserDefaults/.test(engineCode) && !/FileManager/.test(engineCode) && !/Archive/.test(engineCode));
check('引擎代码里没有 WKWebView / 读取 App 沙盒路径',
  !/WKWebView/.test(engineCode) && !/NSHomeDirectory|documentDirectory/.test(engineCode));
check('引擎里没有 dr_py / LGPL 字样', !/dr_py|LGPL/i.test(engine));
check('缓存文件里没有 dr_py / LGPL 字样', !/dr_py|LGPL/i.test(cache));
check('生成脚本里没有 dr_py 源码路径（只允许 404.jpg 占位 URL）',
  !/dr_py\/(?!main\/404\.jpg)/.test(coreOut) && !/dr_py\/(?!main\/404\.jpg)/.test(drpy2Out));
const hostCode = codeOf(hostOut);
check('宿主垫片代码里没有 require / fs / UserDefaults',
  !/\brequire\s*\(/.test(hostCode) && !/\bfs\./.test(hostCode) && !/UserDefaults/.test(hostCode));
check('宿主垫片的 local 只是内存 KV（不落盘）',
  /var store = \{\};/.test(hostOut) && !/localStorage/.test(hostOut));

// 六环节映射
check('引擎暴露 check/home/classes/list/search/detail',
  ['func check(source: VodSource) async -> VodStatus', 'func home(source: VodSource) async throws -> String',
    'func classes(source: VodSource) async throws -> [VodClass]',
    'func list(source: VodSource, typeId: String, page: Int) async throws -> [VodItem]',
    'func search(source: VodSource, title: String, timeout: TimeInterval? = nil) async throws -> [VodItem]',
    'func detail(source: VodSource, vodId: String) async throws -> VodItem?']
    .every((sig) => engine.includes(sig)));
check('search 调 __DRPY__.search(wd, false, pg)',
  /callDRPY\("search", args: \[wd, false, 1\]/.test(engine));
check('category 调 category(tid, pg, "", "")',
  /callDRPY\("category", args: \[tid, pg, "", ""\]/.test(engine));
check('detail 调 detail(vodId)', /callDRPY\("detail", args: \[vid\]/.test(engine));
check('home 调 home()', /callDRPY\("home", args: \[\]/.test(engine));
check('结果交给 VodParser.parseList / parseClasses',
  /VodParser\.parseList/.test(engine) && /VodParser\.parseClasses/.test(engine));
check('丢掉 drpy2 的 no_data 兜底条目', /no_data/.test(engine));
check('req 走统一网络护栏（http(s) + 私网/loopback 拦截）',
  /VodNetGuard\.rejection\(for: url, requireHTTPS: false\)/.test(engine) &&
  /scheme == "http" \|\| scheme == "https"/.test(source) &&
  /isPrivateIPv4|isPrivateIPv6/.test(source));
check('SSRF：覆盖 loopback / RFC1918 / 链路本地 / IPv6 本地地址',
  /a == 127/.test(source) && /a == 10/.test(source) && /a == 192 && b == 168/.test(source) &&
  /169 && b == 254/.test(source) && /fe80/.test(source) && /fc00::\/7/.test(source));
check('规则下载强制 HTTPS（含重定向逐跳）',
  /requireHTTPS: true/.test(cache) && /willPerformHTTPRedirection/.test(source));
check('超时/取消不是假装：有 timeout 错误与 CancellationError 路径',
  /VodJSError\.timeout/.test(engine) && /CancellationError/.test(engine) &&
  /discard\(rt, sourceId:/.test(engine));
check('缓存失效：内容哈希 + 下载代次 + stale 上限',
  /sha256/.test(cache) && /generation/.test(cache) && /ruleStaleTTL/.test(source));
check('修复一：规则求值先清空旧 rule，再兼容局部绑定与 globalThis.rule',
  engine.includes('try { rule = undefined; }') &&
  engine.includes('try { globalThis.rule = undefined; }') &&
  engine.includes('typeof g.rule !== "undefined"'));
check('修复一：不会直接全局求值规则源码（drpy2 顶层 let rule 会冲突）',
  !engine.includes('context.evaluateScript(ruleText') &&
  engine.includes('VodJSError.ruleMissing('));
check('修复一：四类规则错误可区分（下载 / HTTP / 求值异常 / 无 rule）',
  source.includes('case ruleDownload') &&
  source.includes('case ruleHTTP') &&
  engine.includes('VodJSError.js(') &&
  engine.includes('VodJSError.ruleMissing('));
check('修复一：规则缓存有结构版本，旧缓存自动失效',
  cache.includes('static let cacheVersion') &&
  cache.includes('(meta.version ?? 1) == Self.cacheVersion') &&
  cache.includes('version: Self.cacheVersion'));
check('req 响应上限 8MB', /maxResponseBytes = 8 \* 1024 \* 1024/.test(source) &&
  /VodJSLimits\.maxResponseBytes/.test(engine));
check('网络层用 ephemeral 会话', /URLSessionConfiguration\.ephemeral/.test(source));

const client = read('MarvelChecklist/VodClient.swift');
check('VodClient 按 kind 分流到引擎',
  /source\.kind == \.js/.test(client) && /VodDrpyEngine\.shared/.test(client));
check('VodClient.check(source:) 存在并保留 check(base:)',
  /func check\(source: VodSource\) async -> VodStatus/.test(client) && /func check\(base: String\) async -> VodStatus/.test(client));
check('VodSourceStore.addJS 已启用 JS 源',
  /func addJS\(name: String, engine: String\?, rule: String\) -> VodSource/.test(client) &&
  /isEnabled: true,[\s\S]{0,120}kind: \.js/.test(client));
check('load() 做一次性迁移（清掉「JS 引擎待接入」）',
  /disabledReason == "JS 引擎待接入"/.test(client) && /migrated/.test(client));

const view = read('MarvelChecklist/VodSourcesView.swift');
check('源卡片不再显示「JS 引擎待接入」', !/JS 引擎待接入/.test(view));
check('JS 源卡片有「JS 规则源」说明', /JS 规则源/.test(view));
check('JS 源有检测按钮（check(s.id) 覆盖两种源）', /Button\("检测"\) \{ check\(s\.id\) \}/.test(view));
check('TVBox 导入后作废这批规则缓存', /VodJSRuleCache\.shared\.invalidate\(ruleURLs:/.test(view));
check('导入后 JS 源也进 checkAll', /addedMac \+ addedJS/.test(view));

say('');
say('E. pbxproj 接线');
const pbx = read('MarvelChecklist.xcodeproj/project.pbxproj');
const count = (s) => pbx.split(s).length - 1;
const PAIRS = [
  ['VodJSSource.swift', 'A1B2C3D4E5F60000F00005', 'A1B2C3D4E5F60000F00006'],
  ['VodJSRuleCache.swift', 'A1B2C3D4E5F60000F00001', 'A1B2C3D4E5F60000F00002'],
  ['VodDrpyEngine.swift', 'A1B2C3D4E5F60000F00003', 'A1B2C3D4E5F60000F00004'],
];
for (const [name, fr, bf] of PAIRS) {
  check(`${name} 接线（fileRef ${count(fr)} / buildFile ${count(bf)}）`, count(fr) === 3 && count(bf) === 2);
}
check('Drpy 作为 folder reference 接线（fileRef 3 / buildFile 2）',
  count('A1B2C3D4E5F60000F00007') === 3 && count('A1B2C3D4E5F60000F00008') === 2);
check('Drpy 是 lastKnownFileType = folder',
  /A1B2C3D4E5F60000F00007 \/\* Drpy \*\/ = \{isa = PBXFileReference; lastKnownFileType = folder; path = Drpy;/.test(pbx));
check('Drpy 进了 Resources phase', pbx.includes('A1B2C3D4E5F60000F00008 /* Drpy in Resources */,'));
check('三个 Swift 文件进了 app target Sources',
  ['VodJSSource.swift in Sources', 'VodJSRuleCache.swift in Sources', 'VodDrpyEngine.swift in Sources']
    .every((n) => pbx.includes(n)));
check('Drpy 目录里的文件名与引擎取的名字一致',
  ['drpy-core-lite.global.js', 'drpy-host.global.js', 'drpy2.global.js']
    .every((f) => exists('MarvelChecklist/Drpy/' + f)));

say('');
if (bad) {
  say(`✗ drpy 引擎自检失败：${bad} 项`);
  process.exit(1);
}
say('✓ drpy 引擎自检通过（假规则全部 example.test，未发出任何真实请求）');
