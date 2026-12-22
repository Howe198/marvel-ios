/* 点播 tab 网格化自测（第八批第 3 步，2026-12-03）。
 *
 * 本机没有 Swift 工具链，布局只能靠 CI 编译 + 模拟器截图核对；这个脚本把
 * 「3 列 2:3 网格 / 卡片只留三行信息 / 分类 chips 在搜索栏下 / 搜索仍按源分组」
 * 这几条结构要求钉在源码上，改坏了就红。
 *
 * 用法：node tools/check-vod-grid.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');
const tab = read('MarvelChecklist/VodTabView.swift');
const shelf = read('MarvelChecklist/ShelfView.swift');
const client = read('MarvelChecklist/VodClient.swift');
const model = read('MarvelChecklist/VodBrowseModel.swift');

let bad = 0;
const ok = (cond, name) => {
  console.log((cond ? '  ✓ ' : '  ✗ ') + name);
  if (!cond) bad++;
};

console.log('PosterView 固定槽位（横版/方版/竖版都不溢出）');
ok(/var width: CGFloat\? = nil/.test(shelf), 'PosterView 有可选 width（不给时行为不变）');
ok(/\.frame\(width: width, height: height\)/.test(shelf), '宽高同时固定，配合 aspect-fill 裁剪');
ok(/aspectRatio\(contentMode: \.fill\)/.test(shelf), '仍是 aspect-fill（不拉伸变形）');

console.log('点播 tab：搜索栏之下是可横滑 chips');
ok(/searchBar\n\s+if query\.trimmingCharacters/.test(tab), '搜索栏仍是第一块');
ok(/private var chipBar: some View/.test(tab), '有 chipBar');
ok(/chip\("最近更新", on: mode == 0\)/.test(tab), '第一个 chip 是「最近更新」');
ok(/ForEach\(model\.categories\)/.test(tab), '分类 chip 来自合并后的 categories');
ok(/ScrollView\(\.horizontal, showsIndicators: false\)/.test(tab), 'chips 一行可横滑');
ok(/"vod-chip-" \+ title/.test(tab), 'chip 有 accessibilityIdentifier vod-chip-*');
ok(/on: mode == 1 && pickedCategory == c\.name/.test(tab), '选中态明确（选中的分类红底）');
ok(/model\.loadCategories\(sources: currentSources\)/.test(tab), '进 tab 即取分类（只取当前渠道的源，否则 chip 无名可点）');
ok(!/modeButton/.test(tab), '旧的「最近更新 / 分类」两段式按钮已去掉');
ok((tab.match(/ForEach\(model\.categories\)/g) || []).length === 1, '分类 chips 只在搜索栏下出现一次（不再内嵌重复一段）');

console.log('点播 tab：2:3 海报网格（列数随宽度，手机 3 列）');
ok(/count: vodColumns/.test(tab) && /Layout\.posterColumns\(pageWidth\)/.test(tab),
  'LazyVGrid 列数走 Layout.posterColumns（iPad 竖屏 5 / 横屏 6）');
ok(/Layout\.posterWidth\(pageWidth: pageWidth, columns: vodColumns, spacing: 10\)/.test(tab),
  '单卡宽度按页面宽度算（手机结果与旧公式一致）');
ok(/vodGrid\(model\.latest\)/.test(tab), '「最近更新」走网格');
ok(/vodGrid\(model\.categoryItems\)/.test(tab), '分类结果走网格');
ok(!/itemRows\(model\.latest/.test(tab) && !/itemRows\(model\.categoryItems/.test(tab), '不再走原来的长列表 itemRows');
ok(/private func vodCard/.test(tab), '有单卡视图 vodCard');
ok(/PosterView\(path: m\.pic, height: w \* 3 \/ 2, corner: 7, width: w\)/.test(tab), '海报 2:3 固定槽位');
ok(/Text\(m\.name\)[\s\S]{0,160}?lineLimit\(2\)/.test(tab), '片名最多 2 行');
ok(/if !m\.year\.isEmpty \{ meta\.append\(m\.year\) \}/.test(tab), '小字含年份（有才显示）');
ok(/if !m\.typeText\.isEmpty \{ meta\.append\(m\.typeText\) \}/.test(tab), '小字含类型（源给了才有）');
ok(/if !remark\.isEmpty \{ meta\.append\(remark\) \}/.test(tab), '小字含更新备注（有才显示）');
ok(/meta\.joined\(separator: " · "\)/.test(tab), '三要素用「 · 」串一行');
ok(!/"个源"/.test(tab), '网格卡片不再出现「N 个源」');
ok(/VodItemDetailView\(merged: m\)/.test(tab), '卡片仍进条目详情（多源在那里挑）');

console.log('搜索结果：保持按源分组列表（PR 声明）');
ok(/vodRow\(name: item\.name/.test(tab), '搜索结果仍按源分块用 vodRow 呈现');
ok(/errorNotes\(model\.searchErrors\)/.test(tab), '搜索失败标注未回退');

console.log('数据口径：类型字段来自源，不编造');
ok(/var typeName: String = ""/.test(client), 'VodItem 有 typeName（缺就空）');
ok(/typeName: str\(raw\["type_name"\]\)/.test(client), '解析 type_name');
ok(/var typeText: String \{ items\.map \{ \$0\.typeName \}\.first\(where: \{ !\$0\.isEmpty \}\) \?\? "" \}/.test(model),
  '合并后取第一个非空 type_name（不拼不猜）');
ok(/var remarkText: String \{ items\.map \{ \$0\.remarks \}/.test(model), '合并后取第一个非空 vod_remarks');

console.log('');
console.log(bad === 0 ? '全部通过' : `失败 ${bad} 项`);
process.exit(bad === 0 ? 0 : 1);
