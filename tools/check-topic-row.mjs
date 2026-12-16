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

/* 2. 展开按钮不在任何详情热区里：小行唯一一个 NavigationLink 只包小行内容，
 *    大行的 footer 跟在「文字列」按钮后面（按钮不含 footer，展开才拿得到点击） */
const iDetail = row.search(/openArea \{\s*\n\s*infoLines/);
const iFooterInCol = row.indexOf('if hasFooter { footer }');
check(iDetail > 0 && iFooterInCol > iDetail, 'footer 排在「文字列」热区之后（独立命中）');
check(/\n\s*if hasFooter \{ footer \}\n/.test(row), 'footer 只在大行列里渲染一次');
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

/* 6. 顶格紧排：大行是一列连续文字（信息 → 理由 → 简介），不再用 minHeight 把列撑到海报高 */
check(/HStack\(alignment: \.top, spacing: 15\)/.test(row), '大行右列顶对齐');
check(!/\.frame\(\s*minHeight/.test(row), '大行不再用 frame(minHeight:) 撑高（第八批返工：那正是空白的根因）');
check(/VStack\(alignment: \.leading, spacing: 5\) \{\s*\n\s*HStack\(alignment: \.top, spacing: 8\)[\s\S]{0,1200}if hasFooter \{ footer \}/.test(row), 'footer 在同一个 VStack 里紧跟文字热区（顺序最后 ≠ 贴底）');
check(/VStack\(alignment: \.leading, spacing: 5\) \{\s*\n\s*if !reasonText\.isEmpty/.test(row), '推荐理由/简介统一 5pt 间距');
check(!/footer\s*\n\s*\.padding\(\.leading, posterW \+ 15\)/.test(row), 'footer 不再靠 leading padding 模拟第二列');

/* 7. 海报尺寸未动 */
/* B 档批次 1 修复：海报改回固定值 —— AX3 实测跟随缩放会把文字列挤到只够一个汉字 */
check(/private var posterW: CGFloat \{ large \? 112 : 42 \}/.test(row) &&
      /private var posterH: CGFloat \{ large \? 168 : 60 \}/.test(row),
      '海报尺寸仍是 112×168（大行）/ 42×60（小行），固定不跟随缩放');

/* 8. 小行不受影响：footer 只在大行那一列里出现 */
check((row.match(/if hasFooter \{ footer \}/g) || []).length === 1, '推荐理由/简介只在大行渲染');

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
