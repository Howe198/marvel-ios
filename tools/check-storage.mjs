/* F1 / H-k / H-m / H-n 静态对照检查（offline）。
 *
 * 这些是「崩溃 / 静默丢数据」类问题，不能只靠跑一遍 UI 看出来；
 * 这里把关键防护点钉死，避免后续重构又把 guard 删掉。
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(ROOT, p), 'utf8');
const say = (...a) => console.log(a.join(' '));
let bad = 0;
const check = (name, ok, extra) => {
  say((ok ? '  ✓ ' : '  ✗ ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

const lib = read('MarvelChecklist/Library.swift');
const watch = read('MarvelChecklist/WatchlistStore.swift');
const vod = read('MarvelChecklist/VodClient.swift');
const archive = read('MarvelChecklist/Archive.swift');
const models = read('MarvelChecklist/Models.swift');
const mine = read('MarvelChecklist/MineView.swift');
const sources = read('MarvelChecklist/VodSourcesView.swift');
const fw = read('MarvelChecklist/Fireworks.swift');
const engine = read('MarvelChecklist/VodDrpyEngine.swift');
const hot = read('MarvelChecklist/HotView.swift');

say('');
say('F1 本机存储损坏');
check('统一隔离键 + 读回校验', /_corrupt_backup/.test(lib) && /quarantine\(key:/.test(lib));
check('数组逐条 lossy 解码', /lossyArray<T: Decodable>/.test(lib) && /dropped/.test(lib));
check('ProgressStore 读失败暂停写盘', /storageBlocked = true/.test(lib) &&
  /guard !storageBlocked else \{ return \}/.test(lib) && /loadError/.test(lib));
check('WatchlistStore 用 lossy + 暂停写盘', /StorageRepair\.lossyArray\(Entry\.self/.test(watch) &&
  /guard !storageBlocked else \{ return \}/.test(watch));
check('Watchlist.Entry 缺字段不 throw', /init\(from decoder: Decoder\)/.test(watch) &&
  /decodeIfPresent\(String\.self, forKey: \.type\)/.test(watch));
check('VodSourceStore lossy + 未知枚举降级', /StorageRepair\.lossyArray\(VodSource\.self/.test(vod) &&
  /VodSourceKind\(rawValue: raw\) \?\? \.maccms/.test(vod) &&
  /VodStatus\(rawValue: raw\) \?\? \.unknown/.test(vod));
check('订阅设置损坏也隔离', /StorageRepair\.quarantine\(key: Self\.storageKey/.test(vod) &&
  /storageBlocked = true/.test(vod));
check('UI 报错 + 重试/放弃', /progress\.loadError/.test(mine) && /watchlist\.retryLoad/.test(mine) &&
  /store\.loadError/.test(sources) && /sub\.retryLoad/.test(sources));
check('UI 只用 Theme 里存在的颜色成员', !/Theme\.accent/.test(mine + sources));

say('');
say('H-k / H-l 坏数据不崩');
check('Double→Int 用 Int(exactly:)', /Int\(exactly: d\)/.test(archive));
check('时间戳有 2100 年上限', /maxTimestampMs/.test(archive) && /4_102_444_800_000/.test(archive));
check('条目 seasons 也限 200 季 / 9999 集', /cleanItemSeasons/.test(archive) &&
  /arr\.prefix\(200\)/.test(archive) && /9999/.test(archive));
check('SeasonMath.total 饱和不溢出', /addingReportingOverflow/.test(models));
check('SeasonMath.stats 按 map 计数，不逐集循环', /for \(key, _\) in map/.test(models) &&
  !/for e in 1\.\.\.s\.eps/.test(models));
check('HotView 重复 id 不 trap', /uniquingKeysWith/.test(hot));
check('烟花跑完自动 paused', /paused: reduceMotion \|\| finished/.test(fw) &&
  /Self\.duration \+ 0\.1/.test(fw));

say('');
say('H-m / H-n 存档');
check('导出前检查 loadError / lists 空', /progress\.loadError/.test(mine) &&
  /watchlist\.loadError/.test(mine) && /store\.lists\.isEmpty/.test(mine));
check('导入校验 Progress 与 Watchlist 两边', /let watchOK = !p\.itemsPresent \|\| watchlist\.persistedMatchesMemory\(\)/.test(mine));
check('回滚后复查并留快照', /let recovered = progress\.persistedMatchesMemory\(\)/.test(mine) &&
  /writeRollbackSnapshot/.test(mine));
check('Watchlist 提供 persistedMatchesMemory', /func persistedMatchesMemory\(\) -> Bool/.test(watch));

say('');
say('H-a 僵尸 JS');
check('作废 runtime 的 deadline 设成过去时间', /rt\.deadline = \.distantPast/.test(engine));
check('performRequest 拒绝 retired / 无 deadline', /!retired, let deadline, Date\(\) < deadline/.test(engine));
check('req 超时取本次调用剩余预算', /let timeout = min\(configured, max\(0\.2, remaining\)\)/.test(engine));
check('等待超时取消底层 fetch', /fetchTask\.cancel\(\)/.test(engine));

say('');
say(bad ? '✗ 有 ' + bad + ' 项不通过' : '✓ F1/H-k/H-m/H-n/H-a 静态检查通过');
process.exit(bad ? 1 : 0);
