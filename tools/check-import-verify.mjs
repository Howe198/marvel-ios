/* 导入落盘校验自测：Swift 跑不起来，这里核对结构是否真的「读回磁盘再比」。
 * 用法：node tools/check-import-verify.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const library = fs.readFileSync(path.join(ROOT, 'MarvelChecklist', 'Library.swift'), 'utf8');
const mine = fs.readFileSync(path.join(ROOT, 'MarvelChecklist', 'MineView.swift'), 'utf8');
const watch = fs.readFileSync(path.join(ROOT, 'MarvelChecklist', 'WatchlistStore.swift'), 'utf8');

let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra) => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

say('ProgressStore.persistedMatchesMemory');
check('从 UserDefaults 重新取 raw', /UserDefaults\.standard\.data\(forKey: defaultsKey\)/.test(library));
check('重新 JSONDecoder 解码 Snapshot', /JSONDecoder\(\)\.decode\(Snapshot\.self, from: raw\)/.test(library));
check('四张表逐项比较（不是只比 count）',
  /\(snap\.done \?\? \[:\]\) == done/.test(library) &&
  /\(snap\.sting \?\? \[:\]\) == sting/.test(library) &&
  /\(snap\.eps \?\? \[:\]\) == eps/.test(library) &&
  /\(snap\.seasons \?\? \[:\]\) == seasons/.test(library));

say('\nMineView.apply 回滚');
check('replace 与 merge 共用同一道 guard', /guard progress\.persistedMatchesMemory\(\) else \{/.test(mine));
check('旧的 expect/actual 自比已删除', !/let expect = mode == "replace"/.test(mine) && !/let actual = progress\.done/.test(mine));
check('失败回滚进度四张表', /progress\.replaceAll\(done: snapDone, sting: snapSting, eps: snapEps, seasons: snapSeasons\)/.test(mine));
check('片单被改过时也回滚', /if p\.itemsPresent \{ watchlist\.restore\(snapWatch\) \}/.test(mine));
check('提示文案「本机记录已恢复」', /本机记录已恢复/.test(mine));
check('覆盖模式保留「备份里没有的清单清空」', /for key in Archive\.knownKeys/.test(mine) &&
  /d\[key\] = p\.done\[key\] \?\? \[:\]/.test(mine));

say('\nWatchlistStore.restore');
check('按 Entry 快照整份恢复', /func restore\(_ snapshot: \[Entry\]\)/.test(watch) && /entries = snapshot/.test(watch));

say('');
say(bad ? '✗ 有 ' + bad + ' 项失败' : '✓ 导入校验结构核对通过');
process.exit(bad ? 1 : 0);
