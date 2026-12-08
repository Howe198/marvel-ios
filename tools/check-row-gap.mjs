/* 2026-12-04 第八批返工自检：专题大行「推荐理由/简介被贴底、中间空一段」。
 *
 * 这一步是纯布局修复，模拟器截图只能事后证明结果；这里守**结构**：
 *   · 文字列里不许有把内容往下推的构造（最小高度撑高 / 列内竖直 Spacer / 底部对齐）；
 *   · footer 必须在同一列里紧跟评分（不是 HStack 下方的第二块）；
 *   · 间距统一 5pt，卡片高度由 max(海报, 文字) 自然决定；
 *   · 小行尺寸与结构不动，简介截断与「展开」口径不回退。
 *
 * 用法：node tools/check-row-gap.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

let failed = 0;
const ok = (c, msg) => {
  console.log((c ? '✓ ' : '✗ ') + msg);
  if (!c) failed++;
};

const row = fs.readFileSync(path.join(process.cwd(), 'MarvelChecklist/ItemRowView.swift'), 'utf8');
const list = fs.readFileSync(path.join(process.cwd(), 'MarvelChecklist/ListDetailView.swift'), 'utf8');

/* 1. 根因构造必须彻底消失 */
ok(!/\.frame\(\s*minHeight/.test(row), '大行没有 frame(minHeight:) 撑高');
const large = row.slice(row.indexOf('private var largeRow'), row.indexOf('private func toggle'));
ok(!/Spacer\(\)/.test(large), '大行里没有无参竖直 Spacer');
ok(!/Spacer\(minHeight:/.test(large), '大行里没有 Spacer(minHeight:) 推高');
ok(!/alignment: \.bottom/.test(large), '大行没有底部对齐');

/* 2. 一列连续文字：信息 → footer，间距 5pt */
ok(/HStack\(alignment: \.top, spacing: 15\)/.test(large), '海报与文字列顶对齐');
ok(/VStack\(alignment: \.leading, spacing: 5\) \{\s*\n\s*openArea \{ infoColumn \}/.test(row), '信息列间距 5pt');
ok(/if hasFooter \{ footer \}/.test(large), 'footer 紧跟信息列（同一 VStack）');
ok(!/\.padding\(\.leading, posterW \+ 15\)/.test(row), 'footer 不再用 leading padding 模拟第二列');
ok(!/\.padding\(\.top, 8\)/.test(row), 'footer 不再额外加 8pt 顶间距');

/* 3. 卡片高度由内容决定：海报仍 112×168，行高不写死 */
/* B 档批次 1：尺寸改由 @ScaledMetric 派生，默认档位仍算出 112×168 / 42×60 */
ok(/sized\(max\(42, basePosterW\), ratio: CGFloat\(112\) \/ 42\)/.test(row) &&
   /sized\(max\(60, basePosterH\), ratio: CGFloat\(168\) \/ 60\)/.test(row), '海报尺寸不变（默认档位 112×168 / 42×60）');
ok(!/frame\(height: large \? posterH/.test(row), '大行不写死行高');

/* 4. 简介口径不回退 */
ok(/lineLimit\(introOpen \? nil : 3\)/.test(row), '简介仍默认 3 行截断');
ok(/if !introText\.isEmpty \{/.test(row), '无简介不渲染整段（不留空段）');
ok(/if !reasonText\.isEmpty \{/.test(row), '无理由不渲染理由段');

/* 5. 展开独立命中：footer 不在任何详情热区里，详情 push 交给列表页 */
ok(row.indexOf('openArea { infoColumn }') < row.indexOf('if hasFooter { footer }'), '展开按钮不在 detail 热区里');
ok(/navigationDestination\(isPresented: detailPresented\)/.test(list), '详情 destination 在清单页（行被回收也不丢）');

/* 6. 小行结构不动 */
const small = row.slice(row.indexOf('private var smallRow'), row.indexOf('private var largeRow'));
ok(/NavigationLink \{/.test(small) && /HStack\(alignment: \.center, spacing: 11\)/.test(small), '小行仍是整行 NavigationLink + 原间距');
ok(!/footer/.test(small), '小行没有 footer');

if (failed) {
  console.error('自检失败：' + failed + ' 项');
  process.exit(1);
}
console.log('\nALL PASS');
