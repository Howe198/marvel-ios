/* 第八批第 2 步自检：专题大行的「顶格紧排 + 推荐理由 + 简介展开」。
 *
 * 这一步是纯渲染改动，运行时行为只能靠模拟器截图看，所以这里守**结构性约束**：
 *   · 「展开」必须在 NavigationLink 之外（否则点它也进详情）；
 *   · 简介默认 3 行、展开态不限，无简介不渲染整段；
 *   · 小行（清单 / 我的片单）尺寸与结构完全不变；
 *   · 推荐理由先取 why，没有才用已有字段拼，不出现编造内容。
 *
 * 用法：node tools/check-topic-row.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(ROOT, p), 'utf8');

let failed = 0;
const check = (ok, msg) => {
  console.log((ok ? '✓ ' : '✗ ') + msg);
  if (!ok) failed++;
};

const row = read('MarvelChecklist/ItemRowView.swift');
const models = read('MarvelChecklist/Models.swift');
const exp = read('tools/export-data.mjs');

/* 1. 展开态是纯视图状态，不写存储 */
check(/@State private var introOpen = false/.test(row), '简介展开态用 @State（不持久化）');
check(!/UserDefaults/.test(row), 'ItemRowView 不碰 UserDefaults');

/* 2. 展开按钮在 NavigationLink 之外：详情 link 的标识必须出现在 footer 之前 */
const iLink = row.indexOf('accessibilityIdentifier("item-detail-link")');
const iFooter = row.indexOf('footer\n                .padding(.leading');
check(iLink > 0 && iFooter > iLink, '「展开」所在的 footer 排在 NavigationLink 之后（独立命中）');
check(/\.accessibilityIdentifier\("intro-toggle"\)/.test(row), '展开按钮有稳定标识 intro-toggle');

/* 3. 简介默认 3 行、展开后不限 */
check(/lineLimit\(introOpen \? nil : 3\)/.test(row), '简介默认截断 3 行，展开后不限行');
check(/introOpen \? "收起" : "展开"/.test(row), '按钮文案随展开态切换');

/* 4. 无简介整段不显示 */
check(/if !introText\.isEmpty \{/.test(row), '无简介的条目不渲染简介段');

/* 5. 推荐理由：why 优先，其次字段拼接 */
check(/let w = item\.why\.trimmingCharacters/.test(row), '推荐理由先读小程序的 why');
check(/if !w\.isEmpty \{ return w \}/.test(row), 'why 有值就直接用，不叠加模板');
check(/parts\.append\("豆瓣 " \+ RateText\.one\(item\.d\)\)/.test(row), '模板里评分走 RateText.one（一位小数口径不回退）');

/* 6. 顶格紧排：大行 HStack 顶对齐 + 右列给足海报高度 */
check(/HStack\(alignment: large \? \.top : \.center, spacing: large \? 15 : 11\)/.test(row), '大行右列顶对齐');
check(/frame\(minHeight: large \? posterH : 0, alignment: \.top\)/.test(row), '大行右列高度对齐海报，理由紧贴评分');

/* 7. 海报尺寸未动 */
check(/large \? 112 : 42/.test(row) && /large \? 168 : 60/.test(row), '海报尺寸仍是 112×168（大行）/ 42×60（小行）');

/* 8. 小行不受影响：footer 只在 large 下出现 */
check(/if large && hasFooter \{/.test(row), '推荐理由/简介只在大行渲染');

/* 9. 数据来源：Item 能解出 cast / genres，导出脚本把缓存并进产物 */
check(/var cast: \[String\]\? = nil/.test(models), 'Item.cast 可选、老数据缺键不炸');
check(/var genres: \[String\]\? = nil/.test(models), 'Item.genres 可选、老数据缺键不炸');
check(/ENRICH_MAP\[str\(x\.id\)\]/.test(exp), '导出脚本按 id 合并补全缓存');
check(/douban-enrich\.json/.test(exp), '补全缓存在 AppData/douban-enrich.json');

if (failed) {
  console.error('自检失败：' + failed + ' 项');
  process.exit(1);
}
console.log('自检通过');
