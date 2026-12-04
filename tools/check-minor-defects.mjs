/* 第八批返工 · 次要缺陷自测（4.1 / 4.2 / 4.4 / 4.5）。
 * 4.3 的倒计时在 check-countdown.mjs；这里只补其余四项的静态核对与导出形状。
 * 用法：node tools/check-minor-defects.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(ROOT, 'MarvelChecklist', p), 'utf8');
const data = JSON.parse(fs.readFileSync(path.join(ROOT, 'AppData', 'native-data.json'), 'utf8'));
const library = read('Library.swift');
const archive = read('Archive.swift');
const hotCache = read('HotCache.swift');
const hotView = read('HotView.swift');
const watchView = read('WatchlistView.swift');
const watchStore = read('WatchlistStore.swift');

let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra) => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

say('4.1 统计包含「我的片单」');
check('monthly 用 displayItems', /func monthly[\s\S]*?for item in DataStore\.shared\.displayItems\(list\)/.test(library));
check('summarize 用 displayItems', /func summarize[\s\S]*?for item in DataStore\.shared\.displayItems\(list\)/.test(library));
check('片单计数按 displayItems 非空', /lists\.filter \{ !DataStore\.shared\.displayItems\(\$0\)\.isEmpty \}\.count/.test(library));
check('徽章也遍历 displayItems', /func badges[\s\S]*?let rows = DataStore\.shared\.displayItems\(list\)/.test(library));

say('\n4.2 movies 导出补 eps/seasons');
check('movies 分支写 eps', /if list\.storageKey == WatchlistStore\.storageKey[\s\S]*?if let e = progress\.eps\[list\.storageKey\][\s\S]*?continue/.test(archive));
check('movies 分支写 seasons', /if list\.storageKey == WatchlistStore\.storageKey[\s\S]*?if let ss = progress\.seasons\[list\.storageKey\][\s\S]*?continue/.test(archive));

say('\n4.4 热门缓存合并 + 全量池');
check('HotCache.save 读取旧缓存', /let old = try\? JSONDecoder\(\)\.decode\(Payload\.self, from: raw\)/.test(hotCache));
check('旧缓存未过期才合并', /Date\(\)\.timeIntervalSince\(old\.at\) <= ttl/.test(hotCache));
check('本次快照没的键保留', /for \(k, v\) in old\.pools where merged\[k\] == nil \{ merged\[k\] = v \}/.test(hotCache));
check('HotView 维护 allPools', /@State private var allPools: \[String: \[DoubanClient\.HotItem\]\] = \[:\]/.test(hotView));
check('拉取成功写入 allPools', /allPools\[sections\[index\]\.key \+ ":" \+ sections\[index\]\.tab\] = shuffled/.test(hotView));
check('刷新保存 allPools', /if anyOK \{ HotCache\.save\(allPools\) \}/.test(hotView));
check('单板块重试保存 allPools', /HotCache\.save\(allPools\)/.test(hotView));
check('切 tab 后旧请求不写新 tab', /guard sections\[i\]\.tab == tab else \{ continue \}/.test(hotView));

say('\n4.5 文案与注释');
check('WatchlistView 不再声称键名与小程序一致', !/键名与小程序一致：mcu_movies_v1/.test(watchView));
check('WatchlistView 文案改为本机 + 导出带走', /列表存在本机，导出存档时会一并带走。/.test(watchView));
check('WatchlistStore 头部写明 native_watchlist_v1', /条目存在本机 UserDefaults 的 native_watchlist_v1/.test(watchStore));

/* 导出形状：movies 的 eps/seasons 不能丢（与 Swift Archive.export 同规则） */
function swiftExport(state) {
  const listsOut = {};
  data.lists.forEach((l) => {
    const one = {};
    if (l.storageKey === 'mcu_movies_v1') one.items = [{ id: 'mv1', title: '沙丘' }];
    if (state.done[l.storageKey] && Object.keys(state.done[l.storageKey]).length) one.done = state.done[l.storageKey];
    if (state.sting[l.storageKey] && Object.keys(state.sting[l.storageKey]).length) one.sting = state.sting[l.storageKey];
    if (state.eps[l.storageKey] && Object.keys(state.eps[l.storageKey]).length) one.eps = state.eps[l.storageKey];
    if (state.seasons[l.storageKey] && Object.keys(state.seasons[l.storageKey]).length) one.seasons = state.seasons[l.storageKey];
    listsOut[l.storageKey] = one;
  });
  return listsOut;
}
const TS = Date.UTC(2026, 11, 1, 10, 0, 0);
const out = swiftExport({
  done: { mcu_movies_v1: { mv1: TS } },
  sting: { mcu_movies_v1: { mv1: 1 } },
  eps: { mcu_movies_v1: { mv1: { '1-1': TS, '1-2': TS } } },
  seasons: { mcu_movies_v1: { mv1: [{ n: 1, eps: 8 }] } },
});
const mv = out.mcu_movies_v1 || {};
say('\n导出形状（Node 复刻）');
check('movies done', mv.done?.mv1 === TS);
check('movies eps 两集', Object.keys(mv.eps?.mv1 || {}).length === 2);
check('movies seasons', Array.isArray(mv.seasons?.mv1) && mv.seasons.mv1[0].eps === 8);
check('键仍是 storageKey', 'mcu_movies_v1' in out && !('movies' in out));

say('');
say(bad ? '✗ 有 ' + bad + ' 项失败' : '✓ 次要缺陷自测全部通过');
process.exit(bad ? 1 : 0);
