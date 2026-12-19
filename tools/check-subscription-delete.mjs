/* 订阅源一键删除（2026-12-19）静态检查。
 *
 * 目标：把「只删订阅源、手动/转手动/TVBox 源保留、失败整体回滚」的口径钉住，
 * 同时验证播放器「填充 / 全屏」挪到底部控制条右端。全部只读仓库文件，不联网。
 *
 * 用法：node tools/check-subscription-delete.mjs
 */
import fs from 'node:fs';
import path from 'node:path';

const root = process.cwd();
let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra = '') => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};
const read = (p) => fs.readFileSync(path.join(root, p), 'utf8');

const client = read('MarvelChecklist/VodClient.swift');
const view = read('MarvelChecklist/VodSourcesView.swift');
const play = read('MarvelChecklist/VodPlayback.swift');

say('A. 删除口径（只删 origin == .subscription，失败整体回滚）');
check('store 有订阅源计数（含已停用）',
  client.includes('var subscriptionSourceCount: Int { sources.filter { $0.origin == .subscription }.count }'));
check('一键删除只删 origin == .subscription',
  client.includes('func deleteSubscriptionSources() -> Int?') &&
  client.includes('sources.removeAll { $0.origin == .subscription }'));
check('删除走 saveVerified，失败恢复 snapshot 并报错',
  /sources\.removeAll \{ \$0\.origin == \.subscription \}[\s\S]{0,320}sources = snapshot[\s\S]{0,120}删除订阅源保存失败，已回滚/.test(client));
check('清空订阅先删源，成功后才清链接',
  /func clear\(\) -> String\?[\s\S]{0,700}deleteSubscriptionSources\(\)[\s\S]{0,700}settings = VodSubscriptionSettings/.test(client));
check('同步语义不变：mergeSubscription 里没有删除',
  (() => {
    const a = client.indexOf('func mergeSubscription');
    const b = client.indexOf('private func load()');
    const merge = a >= 0 && b > a ? client.slice(a, b) : '';
    return merge.length > 0 && !merge.includes('removeAll') && !merge.includes('.remove(');
  })());
check('删除 JS 订阅源时清规则缓存与 JSContext',
  client.includes('targets.compactMap { $0.jsRule }') &&
  client.includes('VodDrpyEngine.shared.forget(sourceId: s.id)'));

say('\nB. 订阅设置页（确认框 / 数量 / 状态提示 / 文案）');
check('清空按钮先弹确认框（不是直接 clear）',
  view.includes('confirmClear = true') &&
  view.includes('confirmationDialog("清空订阅并删除源？"') &&
  !view.includes('store.clear()\n'));
check('清空确认框写清会删 N 个订阅源',
  view.includes('清空并删除 \\(subscriptionCount) 个订阅源'));
check('一键删除按钮带数量，无订阅源时禁用',
  view.includes('删除全部订阅源（\\(subscriptionCount)）') &&
  /\.disabled\(subscriptionCount == 0\)/.test(view));
check('删除完成给状态提示',
  view.includes('subscription-action-status') &&
  view.includes('已删除 \\(removed) 个订阅源'));
check('文案说明清空会一并删除订阅源',
  view.includes('清空订阅会一并删除由订阅同步的源') &&
  !view.includes('可随时清空链接只用手动源'));

say('\nC. 过滤口径模拟（example.test 假数据）');
/* 与 Swift 同一过滤条件：origin == 'subscription'。手动、已转手动、TVBox 渠道都不能动。 */
const sources = [
  { name: 'sub-a.example.test', origin: 'subscription', channel: 'regular', isEnabled: true },
  { name: 'sub-b.example.test', origin: 'subscription', channel: 'regular', isEnabled: false },
  { name: 'manual.example.test', origin: 'manual', channel: 'regular', isEnabled: true },
  { name: 'converted.example.test', origin: 'manual', channel: 'regular', isEnabled: true },
  { name: 'tvbox.example.test', origin: 'manual', channel: 'tvbox', isEnabled: true },
];

function deleteSubscription(list, saveOK = true) {
  const snapshot = list.map((s) => ({ ...s }));
  const left = list.filter((s) => s.origin !== 'subscription');
  if (!saveOK) return { ok: false, list: snapshot, removed: 0 };
  return { ok: true, list: left, removed: list.length - left.length };
}

const okRun = deleteSubscription(sources);
check('数量 = 2（含已停用的订阅源）', okRun.removed === 2 && okRun.list.length === 3);
check('手动源保留', okRun.list.some((s) => s.name === 'manual.example.test'));
check('已转手动源保留', okRun.list.some((s) => s.name === 'converted.example.test'));
check('TVBox 渠道源保留', okRun.list.some((s) => s.name === 'tvbox.example.test' && s.channel === 'tvbox'));
check('保存失败整体回滚（源一个不少）',
  (() => {
    const fail = deleteSubscription(sources, false);
    return !fail.ok && fail.removed === 0 && fail.list.length === sources.length;
  })());

say('\nD. 播放器按钮位置（2026-12-19 反馈）');
check('填充 / 全屏已挪到播放器底部控制条右端',
  /填充 \/ 全屏从右上角挪到播放器底部控制条右端[\s\S]{0,1000}playerChip\(fillMode \? "适配" : "填充"/.test(play));
check('右上只保留投屏',
  (() => {
    const start = play.indexOf('HStack(spacing: 8) {');
    const end = play.indexOf('.padding(.top, 8)', start);
    if (start < 0 || end < 0) return false;
    const top = play.slice(start, end);
    return top.includes('playerChip("投屏")') && !top.includes('playerChip(fillMode');
  })());
check('底部按钮仍在安全区、44pt 热区',
  play.includes('padding(.bottom, 6)') &&
  play.includes('frame(minWidth: 44, minHeight: 44)'));

say('');
if (bad) {
  say(`✗ ${bad} 项不通过`);
  process.exit(1);
}
say('✓ 订阅源删除 / 播放器按钮位置静态检查通过');
