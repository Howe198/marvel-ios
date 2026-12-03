/* 键盘自动收起自测（第八批第 6 步，2026-12-03）。
 *
 * 钉住三件事：① 四处输入都接了「提交/进详情/滚动」三条收起路径；
 *            ② 收起只是失焦，不改搜索的防抖/接力逻辑（不误伤）；
 *            ③ 不引键盘通知、不写 UIKit 黑魔法。
 *
 * 用法：node tools/check-keyboard.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const root = path.resolve(import.meta.dirname, '..');
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');
const hot = read('MarvelChecklist/HotView.swift');
const vod = read('MarvelChecklist/VodTabView.swift');
const watch = read('MarvelChecklist/WatchlistView.swift');
const sources = read('MarvelChecklist/VodSourcesView.swift');

let bad = 0;
const ok = (cond, name) => {
  console.log((cond ? '  ✓ ' : '  ✗ ') + name);
  if (!cond) bad++;
};
const count = (s, re) => (s.match(re) || []).length;

console.log('首页搜索（HotView）');
ok(/@FocusState private var searchFocused: Bool/.test(hot), '有 FocusState');
ok(/\.scrollDismissesKeyboard\(\.immediately\)/.test(hot), '滚动即收键盘');
ok(/\.onSubmit \{\s*\n\s*searchFocused = false/.test(hot), '提交后收键盘');
ok(count(hot, /simultaneousGesture\(TapGesture\(\)\.onEnded \{ searchFocused = false \}\)/g) >= 2,
  '点候选 / 点接力结果进详情时都收键盘', 'count=' + count(hot, /simultaneousGesture/g));
ok(/scheduleSuggest\(query, immediate: true\)/.test(hot), '提交仍走原来的立即搜索（防抖逻辑未改）');
ok(/\.onChange\(of: query\) \{ _, v in scheduleSuggest\(v\) \}/.test(hot), '输入防抖未改');

console.log('点播搜索（VodTabView）');
ok(/@FocusState private var searchFocused: Bool/.test(vod), '有 FocusState');
ok(/\.focused\(\$searchFocused\)/.test(vod), '搜索框接了焦点');
ok(/\.scrollDismissesKeyboard\(\.immediately\)/.test(vod), '滚动即收键盘');
ok(/\.onSubmit \{\s*\n\s*searchFocused = false\s*\n\s*runSearch\(\)/.test(vod), '提交后收键盘（再发请求）');
ok(/Button\("搜索"\) \{\s*\n\s*searchFocused = false\s*\n\s*runSearch\(\)/.test(vod), '点「搜索」按钮也收键盘');
ok(/simultaneousGesture\(TapGesture\(\)\.onEnded \{ searchFocused = false \}\)/.test(vod), '点结果进详情时收键盘');
ok(/func runSearch\(\)/.test(vod), '搜索入口仍是 runSearch（未改逻辑）');

console.log('我的片单搜索（WatchlistView，同款组件顺带修）');
ok(/@FocusState private var searchFocused: Bool/.test(watch), '有 FocusState');
ok(/\.scrollDismissesKeyboard\(\.immediately\)/.test(watch), '滚动即收键盘');
ok(/\.onSubmit \{\s*\n\s*searchFocused = false/.test(watch), '提交后收键盘');
ok(/simultaneousGesture\(TapGesture\(\)\.onEnded \{ searchFocused = false \}\)/.test(watch), '点候选进详情时收键盘');

console.log('点播源管理 + 批量导入（VodSourcesView）');
ok(count(sources, /@FocusState private var focused: Field\?/g) === 2, '两个表单各有 FocusState', 'count=' + count(sources, /@FocusState/g));
ok(count(sources, /private enum Field \{/g) === 2, '两个表单各有字段枚举');
ok(/\.focused\(\$focused, equals: \.name\)/.test(sources) && /\.focused\(\$focused, equals: \.base\)/.test(sources),
  '添加/编辑源：名称与地址各自可失焦');
ok(/\.focused\(\$focused, equals: \.link\)/.test(sources) && /\.focused\(\$focused, equals: \.text\)/.test(sources),
  '批量导入：链接框与粘贴框各自可失焦');
ok(/private func save\(\) \{\s*\n\s*focused = nil/.test(sources), '保存时先收键盘');
ok(/Button\("下载并导入"\) \{\s*\n\s*focused = nil/.test(sources), '点「下载并导入」时收键盘');
ok(/Button\("导入粘贴内容"\) \{\s*\n\s*focused = nil/.test(sources), '点「导入粘贴内容」时收键盘');
ok(count(sources, /\.scrollDismissesKeyboard\(\.immediately\)/g) === 2, '两个 Form 都能滚动收键盘');

console.log('不误伤 / 不引黑魔法');
ok(!/UIApplication\.shared\.sendAction|resignFirstResponder|keyboardWillShow|NotificationCenter/.test(hot + vod + watch + sources),
  '没有键盘通知 / resignFirstResponder 这类旁路');
ok(/\.textInputAutocapitalization\(\.never\)/.test(vod) && /\.autocorrectionDisabled\(\)/.test(vod),
  '输入框原有设置未动');
ok(/onSubmit \{ focusPick|scheduleSuggest/.test(hot), '首页提交仍是原搜索路径');

console.log('');
console.log(bad === 0 ? '全部通过' : `失败 ${bad} 项`);
process.exit(bad === 0 ? 0 : 1);
