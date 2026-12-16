/* drpy 运行时构建脚本（PR-B 任务 2）。
 *
 * 输入（tools/drpy-vendor/，原样保留上游文件，可追溯）：
 *   · drpy-core-lite.min.js  ← dist/drpy-core-lite.min.js
 *   · drpy2.min.js           ← src/drpy2.min.js
 *   · LICENSE                ← 上游 MIT 许可证原文
 *   · drpy-host.shim.js      ← 本仓库自己写的宿主垫片（非第三方）
 *
 * 输出（MarvelChecklist/Drpy/，作为 folder reference 打进 App Bundle）：
 *   · drpy-core-lite.global.js   ESM → 全局脚本
 *   · drpy-host.global.js        宿主垫片（pdfh/pdfa/pd/joinUrl/local 内存 KV）原样拷贝
 *   · drpy2.global.js            ESM → 全局脚本
 *   · LICENSE-drpy-webpack.txt   MIT 全文 + 来源 URL + commit + 版本
 *
 * 改写规则（只做确定性替换，不做压缩/混淆/美化）：
 *   1. `export{a as B,c}` / `export{...};` → `globalThis.B=a;globalThis.c=c;`
 *   2. `export const Buffer=o.Buffer;`    → `globalThis.Buffer=o.Buffer;`
 *   3. drpy2 顶部 `import{cheerio,模板}from"...";` 删除（两个名字由 core-lite 的
 *      全局脚本先写好：globalThis.cheerio / globalThis["模板"]）
 *   4. drpy2 末尾 `export default{...};` → `globalThis.__DRPY__={...};`
 *
 * 之所以不保留 ESM：JavaScriptCore 的 evaluateScript 只吃脚本，没有模块解析器。
 *
 * 用法：node tools/build-drpy-runtime.mjs
 * 可重复运行：输入不变 → 输出字节完全相同（脚本末尾会打印输入/输出的 sha256）。
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';

const root = process.cwd();
const vendorDir = path.join(root, 'tools', 'drpy-vendor');
const outDir = path.join(root, 'MarvelChecklist', 'Drpy');

const SOURCE = {
  repo: 'https://github.com/hjdhnx/drpy-webpack',
  commit: 'b2e91c64b49f9db4e4210075ceec0c5a9d392c94',
  version: '3.9.52beta3（20250801）',
  license: 'MIT',
};

const INPUT_SHA256 = {
  // 上游文件指纹：上游一旦变更（换 commit / 换包）这里必须先改，避免"悄悄换引擎"
  'drpy-core-lite.min.js': 'e88c529cdfe280177216efb44b14a503e32319932333896f22fe59304cd88d8e',
  'drpy2.min.js': '8b4568984b7e2e0b13d4fb181ac0d362226292c00b86136e8efd529b6fa3cb55',
};

const read = (name) => fs.readFileSync(path.join(vendorDir, name), 'utf8');
const sha256 = (buf) => crypto.createHash('sha256').update(buf).digest('hex');

function must(cond, message) {
  if (!cond) {
    console.error('✗ ' + message);
    process.exit(1);
  }
}

function banner(inFile, extra) {
  return [
    '/* 自动生成，请勿手改 —— 改 tools/build-drpy-runtime.mjs 或 tools/drpy-vendor/ 后重跑。',
    ' *',
    ` * 来源：${SOURCE.repo}`,
    ` * 固定 commit：${SOURCE.commit}`,
    ` * 版本：${SOURCE.version}`,
    ` * 许可证：${SOURCE.license}（全文见同目录 LICENSE-drpy-webpack.txt）`,
    ` * 上游文件：${inFile}`,
    ' * 生成命令：node tools/build-drpy-runtime.mjs',
    ` * 改写：${extra}`,
    ' */',
    '',
  ].join('\n');
}

// ---- 输入指纹 ----
for (const [name, expected] of Object.entries(INPUT_SHA256)) {
  const actual = sha256(fs.readFileSync(path.join(vendorDir, name)));
  must(actual === expected,
    `tools/drpy-vendor/${name} 的 sha256 与锁定值不符（期望 ${expected}，实际 ${actual}）——` +
    '上游换了版本就必须同步改本脚本、LICENSE 与 PR 说明');
}

const coreSrc = read('drpy-core-lite.min.js');
const drpy2Src = read('drpy2.min.js');
const licenseSrc = read('LICENSE');
const shimSrc = read('drpy-host.shim.js');

must(/MIT License/.test(licenseSrc) && /hjdhnx/.test(licenseSrc), 'LICENSE 不是预期的 MIT 文本');
// 红线：只引 MIT 的 drpy2 + core-lite，不许混进 LGPL 的 dr_py 源码。
// 注：drpy2 里有 "无数据,防无限请求" 兜底条目的图片地址指向 dr_py/main/404.jpg，
// 那只是一条硬编码占位 URL，不是 LGPL 代码；引擎侧会把 vod_id=no_data 的兜底条目丢掉。
must(!/LGPL/.test(coreSrc) && !/LGPL/.test(drpy2Src), '上游文件里出现了 LGPL 字样');
must(!/dr_py\/(?!main\/404\.jpg)/.test(drpy2Src), 'drpy2 里出现了 dr_py 路径，先核对是否夹带了 LGPL 代码');

// ---- core-lite：ESM → 全局 ----
// 只改文件**末尾**那一小段模块级 export。core-lite 里有内嵌成字符串的模块源码
// （buffer polyfill 的 UMD 里就有一句 `export{Buffer};`），全局正则会把字符串改坏。
const tailAnchor = coreSrc.lastIndexOf('export{');
must(tailAnchor > 0 && tailAnchor > coreSrc.length - 2000,
  'core-lite 末尾没有找到模块级 export{...}（上游结构变了，先核对再改本脚本）');

let coreHead = coreSrc.slice(0, tailAnchor);
let coreTail = coreSrc.slice(tailAnchor);
let coreExportGroups = 0;
let coreExportConsts = 0;

coreTail = coreTail.replace(/export\s*\{([^}]*)\}\s*;?/g, (_all, body) => {
  coreExportGroups++;
  const parts = body.split(',').map((x) => x.trim()).filter(Boolean).map((one) => {
    const m = one.match(/^([^\s]+)\s+as\s+([^\s]+)$/);
    const local = m ? m[1] : one;
    const exported = m ? m[2] : one;
    return `globalThis[${JSON.stringify(exported)}]=${local};`;
  });
  return parts.join('');
});

coreTail = coreTail.replace(/export\s+const\s+([A-Za-z_$][\w$]*)\s*=\s*([^;]+);/g, (_all, name, expr) => {
  coreExportConsts++;
  return `globalThis[${JSON.stringify(name)}]=${expr};`;
});

must(coreExportGroups === 1, `core-lite 尾部 export{...} 组数应为 1，实际 ${coreExportGroups}`);
must(coreExportConsts === 1, `core-lite 尾部 export const 应为 1（Buffer），实际 ${coreExportConsts}`);
must(!/(^|\n)\s*(import|export)\s/.test(coreTail), 'core-lite 尾部改写后仍有 import/export');

const coreOut = coreHead + coreTail;

// ---- drpy2：删 import，export default → 全局 ----
let drpy2Out = drpy2Src;
const importMatch = drpy2Out.match(/^import\s*\{[^}]*\}\s*from\s*["'][^"']*["'];?/m);
must(!!importMatch, 'drpy2 顶部没有找到预期的 import 行（上游结构变了，先核对再改本脚本）');
drpy2Out = drpy2Out.replace(importMatch[0], '');

must(/export\s+default\s*\{/.test(drpy2Out), 'drpy2 末尾没有找到 export default{...}');
const defaultExports = (drpy2Out.match(/export\s+default\s*\{/g) || []).length;
must(defaultExports === 1, `drpy2 的 export default 应为 1，实际 ${defaultExports}`);
drpy2Out = drpy2Out.replace(/export\s+default\s*\{/, 'globalThis.__DRPY__={');
must(!/(^|\n)\s*(import|export)\s/.test(drpy2Out), 'drpy2 改写后仍有顶层 import/export');

// drpy2 依赖 core-lite 的两个导出名（import 行删掉后靠全局解析）
must(coreOut.includes('globalThis["cheerio"]=m;'), 'core-lite 未导出 cheerio');
must(coreOut.includes('globalThis["模板"]=i;'), 'core-lite 未导出 模板');

// ---- 组装输出 ----
const files = {};

files['drpy-core-lite.global.js'] = banner(
  'drpy-core-lite.min.js',
  'export{a as B,...} → globalThis.B=a;...；export const Buffer → globalThis.Buffer'
) + coreOut;

files['drpy-host.global.js'] = [
  '/* 自动生成，请勿手改 —— 源文件 tools/drpy-vendor/drpy-host.shim.js（本仓库自有代码，MIT）。',
  ' *',
  ' * 宿主垫片：drpy-core-lite 不含 DOM 解析，也没有 pdfh / pdfa / pd / joinUrl / local，',
  ' * 而 drpy2 在加载时就引用它们（const defaultParser={pdfh,...}、urljoin→joinUrl）。',
  ' * 这里补最小实现，能力边界写在源文件顶部注释里。',
  ' * 生成命令：node tools/build-drpy-runtime.mjs',
  ' */',
  '',
  shimSrc,
].join('\n');

files['drpy2.global.js'] = banner(
  'drpy2.min.js',
  '删除 import（cheerio/模板 走 core-lite 的全局）；export default{...} → globalThis.__DRPY__={...}'
) + drpy2Out;

files['LICENSE-drpy-webpack.txt'] = [
  'drpy 运行时第三方代码许可证',
  '================================',
  '',
  `来源仓库：${SOURCE.repo}`,
  `固定 commit：${SOURCE.commit}`,
  `版本：${SOURCE.version}`,
  '许可证：MIT',
  '',
  '引入的文件（原样保存在 tools/drpy-vendor/，由 tools/build-drpy-runtime.mjs 生成到本目录）：',
  '  · dist/drpy-core-lite.min.js  → MarvelChecklist/Drpy/drpy-core-lite.global.js',
  '  · src/drpy2.min.js            → MarvelChecklist/Drpy/drpy2.global.js',
  '',
  '改写范围：只做 ESM → 全局脚本的机械替换（导出改 globalThis 赋值、删除 import 行），',
  '未改动业务逻辑、未压缩、未混淆、未新增网络行为。',
  '',
  '本目录其余两个文件（drpy-host.global.js / 本文件）由本仓库生成，不是上游代码。',
  '',
  '----------------------------------------------------------------------',
  '',
  licenseSrc.trim(),
  '',
].join('\n');

fs.mkdirSync(outDir, { recursive: true });
for (const [name, content] of Object.entries(files)) {
  fs.writeFileSync(path.join(outDir, name), content);
}

// ---- 指纹报告 ----
const rows = [['输入 tools/drpy-vendor/', 'drpy-core-lite.min.js', INPUT_SHA256['drpy-core-lite.min.js'], coreSrc.length]];
rows.push(['输入 tools/drpy-vendor/', 'drpy2.min.js', INPUT_SHA256['drpy2.min.js'], drpy2Src.length]);
rows.push(['输入 tools/drpy-vendor/', 'drpy-host.shim.js', sha256(Buffer.from(shimSrc)), shimSrc.length]);
for (const [name, content] of Object.entries(files)) {
  rows.push(['输出 MarvelChecklist/Drpy/', name, sha256(Buffer.from(content)), content.length]);
}
console.log('✓ drpy 运行时已生成（' + Object.keys(files).length + ' 个文件）');
for (const [dir, name, hash, bytes] of rows) {
  console.log(`  ${hash}  ${String(bytes).padStart(8)} B  ${dir}${name}`);
}
