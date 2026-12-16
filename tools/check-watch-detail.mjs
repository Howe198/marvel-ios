/* 详情入口自测：清单详情的小行 + 我的片单的 WatchRow 都必须能进 HomeDetailView，
 * 且打卡按钮不能被包进 NavigationLink 的 label（会抢手势）。
 * 用法：node tools/check-watch-detail.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(ROOT, 'MarvelChecklist', p), 'utf8');
const itemRow = read('ItemRowView.swift');
const listDetail = read('ListDetailView.swift');
const watchView = read('WatchlistView.swift');
const detail = read('HomeDetailView.swift');

let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra) => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

say('清单详情（p11 已修，回归核对）');
check('小行是 NavigationLink 进 HomeDetailView', /private var smallRow[\s\S]*?NavigationLink \{\s*HomeDetailView\(item: item, listKey: storageKey\)/.test(itemRow));
check('打卡圆点与 NavigationLink 是兄弟节点', /NavigationLink \{[\s\S]*?\.accessibilityIdentifier\("item-detail-link"\)[\s\S]*?\n\s*checkCircle/.test(itemRow));
check('大行 openArea 仍只包海报/标题/信息行/chevron', /openArea \{ poster \}/.test(itemRow) && /openArea \{\s*\n\s*titleText/.test(itemRow) && /openArea \{\s*\n\s*infoLines/.test(itemRow));

say('\n我的片单 WatchRow');
check('内容块是 NavigationLink', /NavigationLink \{\s*detail\s*\} label: \{/.test(watchView));
check('详情入口有可测标识', /watch-detail-link-\\\(entry\.id\)/.test(watchView));
check('打卡按钮在 NavigationLink 之外', /\.accessibilityIdentifier\("watch-detail-link-\\\(entry\.id\)"\)[\s\S]*?Button\(action: onToggle\)/.test(watchView));
check('删除按钮在 NavigationLink 之外', /Button\(action: onToggle\)[\s\S]*?Button\(action: onDelete\)/.test(watchView));
check('更新提示也在链接之外', /Button\(action: onDelete\)[\s\S]*?if let up = update[\s\S]*?Button\(action: onAck\)/.test(watchView));
check('detail 用 Entry 构造 Suggestion', /HomeDetailView\(suggestion: DoubanClient\.Suggestion\([\s\S]*?id: entry\.doubanId, title: entry\.title/.test(watchView));

say('\nHomeDetailView 的片单分支');
check('能识别 watchlistEntry', /private var watchlistEntry: WatchlistStore\.Entry\?/.test(detail));
check('逐集上下文优先用片单键', /if let e = watchlistEntry \{ return \(WatchlistStore\.storageKey, e\.id\) \}/.test(detail));

say('');
say(bad ? '✗ 有 ' + bad + ' 项失败' : '✓ 详情入口结构核对通过');
process.exit(bad ? 1 : 0);
