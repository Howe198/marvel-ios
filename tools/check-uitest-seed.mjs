/* B 档验收基建自测：UI 截图数据 seed（`-uitest-seed` 门控）。
 *
 * 守的是「可静态判定」的那部分：
 *   · 门控只在 MarvellChecklistApp.init() 里，正常启动一条 seed 也不跑；
 *   · seed 无副作用（不放烟花 / 无触觉 / 不发网络），只写 native_* 键；
 *   · DataStore 的 fixture 注入口只被 seed 调，TopicsView 的去重集合没被动；
 *   · 两个测试文件都先设 launchArguments 再 launch()，既有锚点 / shot 名仍在；
 *   · pbxproj 的 UUID 集合与 HEAD 一致（本批零接线）。
 *
 * 用法：node tools/check-uitest-seed.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import { execSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(ROOT, 'MarvelChecklist', p), 'utf8');
const readRel = (p) => fs.readFileSync(path.join(ROOT, p), 'utf8');
/* 「没有做某事」类断言先剥注释：注释里提到这些名字会让负面断言误红。 */
const codeOf = (src) => src
  .replace(/\/\*[\s\S]*?\*\//g, '')
  .replace(/^\s*\/\/.*$/gm, '');

let bad = 0;
const say = (...a) => console.log(a.join(' '));
const check = (name, ok, extra) => {
  say((ok ? '  ok   ' : '  FAIL ') + name + (extra ? '  ' + extra : ''));
  if (!ok) bad++;
};

const appSrc = read('MarvelChecklistApp.swift');
const appCode = codeOf(appSrc);
const library = read('Library.swift');
const topics = read('TopicsView.swift');

/* ===== ① 门控：只在 App.init 的 if 里调一次 ===== */
say('\n① 门控（正常启动零变化）');
check('MarvelChecklistApp 读 CommandLine.arguments 的 -uitest-seed',
  /CommandLine\.arguments\.contains\("-uitest-seed"\)/.test(appCode));
check('UITestSeed.apply() 只出现在那个 if 里',
  /if CommandLine\.arguments\.contains\("-uitest-seed"\) \{\s*UITestSeed\.apply\(\)\s*\}/.test(appCode));
check('UITestSeed.apply() 全文件只出现 1 次',
  (appCode.match(/UITestSeed\.apply\(\)/g) || []).length === 1);

/* ===== ② seed 无副作用 ===== */
say('\n② seed 无副作用');
const seedStart = appSrc.indexOf('enum UITestSeed {');
const seedCode = seedStart >= 0 ? codeOf(appSrc.slice(seedStart)) : '';
check('有 enum UITestSeed', seedStart >= 0);
const forbidden = ['ProgressStore', '.toggle(', 'FireworksCenter', 'UIImpactFeedbackGenerator', 'URLSession'];
const hits = forbidden.filter((f) => seedCode.includes(f));
check('UITestSeed 不碰 ' + forbidden.join(' / '), hits.length === 0, hits.length ? '命中：' + hits.join(',') : '');

/* ===== ③ 只写 native_* 键 ===== */
say('\n③ 只写 native_* 键（forKey: 字面量）');
const forKeys = [...seedCode.matchAll(/forKey:\s*"([^"]+)"/g)].map((m) => m[1]);
check('有 3 个 forKey: 字面量（片单 / 打卡 / 热门暂存）', forKeys.length === 3, `实际 ${forKeys.length}：${forKeys.join(', ')}`);
const notNative = forKeys.filter((k) => !k.startsWith('native_'));
check('每个 forKey: 字面量都以 native_ 开头', notNative.length === 0, notNative.length ? '违规：' + notNative.join(',') : '');
check('三处键名正确',
  forKeys.includes('native_watchlist_v1') && forKeys.includes('native_progress_v1')
  && forKeys.includes('native_hot_cache_v1'));
check('更新提示三键走 UpdateAlertStore 的公开常量',
  ['pendingKey', 'seenKey', 'checkKey'].every((k) => seedCode.includes(`UpdateAlertStore.${k}`)));
check('seed 里没有直接写 mcu_* 的 forKey', !forKeys.some((k) => k.startsWith('mcu_')));

/* ===== ④ fixture 注入口只被 seed 调 ===== */
say('\n④ DataStore 的 fixture 注入口');
check('DataStore 里有 uiTestInjectFixtureList', /func uiTestInjectFixtureList\(\)/.test(library));
check('注入口在 DataStore 类内（displayItems 之后）',
  /func displayItems\(_ list: ListDef\)[\s\S]*?func uiTestInjectFixtureList\(\)/.test(library));
const swiftFiles = fs.readdirSync(path.join(ROOT, 'MarvelChecklist')).filter((f) => f.endsWith('.swift'));
const callFiles = swiftFiles.filter((f) => read(f).includes('uiTestInjectFixtureList'));
/* 只数带括号的引用：注释里提名字不算。 */
const callCount = swiftFiles.reduce((n, f) => n + (read(f).match(/uiTestInjectFixtureList\(\)/g) || []).length, 0);
check('全工程只有 2 处（定义 + 调用）', callCount === 2, `实际 ${callCount}：${callFiles.join(', ')}`);
check('调用点在 UITestSeed 里', seedCode.includes('DataStore.shared.uiTestInjectFixtureList()'));
check('其他 Swift 文件没有调用它', callFiles.every((f) => f === 'Library.swift' || f === 'MarvelChecklistApp.swift'));

/* ===== ⑤ 锚点字符串 + 去重集合 ===== */
say('\n⑤ fixture 的锚点与去重集合');
const ANCHOR = '终局之战往后 · 追到《毁灭之日》';
const nativeJson = JSON.parse(readRel('AppData/native-data.json'));
const endgame = (nativeJson.lists || []).find((l) => l.key === 'endgame') || { items: [] };
check('native-data.json 里 endgame 的 short 就是这份锚点', endgame.short === ANCHOR, `实际：${endgame.short}`);
check('fixture 的 short 照抄 src.short（= endgame 的 short，一字不差）',
  /short: src\.short/.test(library));
check('端到端锚点串在两个测试文件里都在（ScreenshotTests / AX3 详情页）',
  readRel('MarvelChecklistUITests/ScreenshotTests.swift').includes(ANCHOR)
  && readRel('MarvelChecklistUITests/DynamicTypeScreenshots.swift').includes(ANCHOR));
check('fixture 的 key 是 uitestFixture', /key: "uitestFixture"/.test(library));
check('fixture 的 storageKey 是 mcu_uitest_v1', /storageKey: "mcu_uitest_v1"/.test(library));
const setBlock = (() => {
  const i = topics.indexOf('listCardsAbsorbedByTopic: Set<String> = [');
  if (i < 0) return '';
  const j = topics.indexOf(']', i);
  return topics.slice(i, j + 1);
})();
check('能读到 TopicsView 的去重集合', setBlock.length > 0);
check('"uitestFixture" 不在去重集合里', setBlock.length > 0 && !setBlock.includes('uitestFixture'));
check('去重集合原有 7 个清单键仍都在',
  ['endgame', 'beginner', 'swOrder', 'annualMovie', 'annualTv', 'emmy', 'appletv']
    .every((k) => setBlock.includes(`"${k}"`)));

/* ===== ⑥ launchArguments 在 launch() 之前 ===== */
say('\n⑥ 两个测试文件的 launchArguments');
const LAUNCH = 'app.launchArguments = ["-uitest-seed"]';
for (const f of ['MarvelChecklistUITests/ScreenshotTests.swift', 'MarvelChecklistUITests/DynamicTypeScreenshots.swift']) {
  const src = readRel(f);
  const n = (src.match(new RegExp(LAUNCH.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'), 'g')) || []).length;
  const at = src.indexOf(LAUNCH);
  const launchAt = src.indexOf('app.launch()', at + 1);
  /* ScreenshotTests：主 tour 1 行 + iPad 适配新增的 testIpadLayout 1 行 = 2 行；
   * DynamicTypeScreenshots 是 2 个既有方法 + 1 个数据页方法 = 3 行。 */
  check(`${path.basename(f)} 的 launchArguments 行数`,
    f === 'MarvelChecklistUITests/ScreenshotTests.swift' ? n === 2 : n === 3, `实际 ${n}`);
  check(`${path.basename(f)} 的 launchArguments 在 app.launch() 之前`, at >= 0 && launchAt > at);
}

/* ===== ⑦ ScreenshotTests 锚点仍在 ===== */
say('\n⑦ ScreenshotTests 的既有锚点');
const shotTests = readRel('MarvelChecklistUITests/ScreenshotTests.swift');
for (const a of [ANCHOR, '"item-detail-link"', '"06b-topic-list"', '"home-search-field"']) {
  check('锚点仍在：' + a, shotTests.includes(a));
}

/* ===== ⑧ DynamicTypeScreenshots 的新方法与新 shot 名 ===== */
say('\n⑧ 数据驱动页的新测试方法');
const ax3 = readRel('MarvelChecklistUITests/DynamicTypeScreenshots.swift');
check('有 testAX3DataPages()', /func testAX3DataPages\(\)/.test(ax3));
for (const s of ['ax3-10-home-detail-series', 'ax3-11-episode-panel', 'ax3-02-search']) {
  check('新 shot 名在：' + s, ax3.includes(`"${s}`));
}
check('新方法不用别处私有工具（工具函数本文件自持）',
  /func testAX3DataPages\(\)[\s\S]*shot\(app, "ax3-10-home-detail-series"\)/.test(ax3));

/* ===== ⑨ pbxproj UUID 集合与 HEAD 一致 ===== */
say('\n⑨ pbxproj 零接线');
const P = 'MarvelChecklist.xcodeproj/project.pbxproj';
const uuids = (s) => new Set([...s.matchAll(/\b([0-9A-F]{24})\b/g)].map((m) => m[1]));
const headText = (() => {
  const gits = ['git', 'C:/Users/admin/Tools/mingit/cmd/git.exe', 'C:/Program Files/Git/cmd/git.exe',
    'D:/Doubao/tools/MinGit/cmd/git.exe'];
  for (const g of gits) {
    try {
      const out = execSync(`"${g}" show HEAD:${P}`, { cwd: ROOT, stdio: ['ignore', 'pipe', 'ignore'] });
      return out.toString('utf8');
    } catch { /* 换下一个 git */ }
  }
  return null;
})();
if (headText == null) {
  check('拿得到 HEAD 版本的 pbxproj（' + P + '）', false, 'git 不可用 → 本条无法核对，请确认 PATH');
} else {
  const now = uuids(readRel(P));
  const head = uuids(headText);
  const added = [...now].filter((u) => !head.has(u));
  const removed = [...head].filter((u) => !now.has(u));
  /* 2026-12-19 在线弹幕是真实新功能，必须把 2 个新文件接进 target；
   * 2026-12-19 iPad 适配新增 Layout.swift（版式常量），同样必须接线；
   * 这里只放行这 6 个 UUID，其它新增/删除仍然算失败。 */
  const danmakuUUIDs = new Set([
    'A1B2C3D4E5F6000010000001',
    'A1B2C3D4E5F6000010000002',
    'A1B2C3D4E5F6000010000003',
    'A1B2C3D4E5F6000010000004',
    'A1B2C3D4E5F6000011000001',
    'A1B2C3D4E5F6000011000002',
  ]);
  const unexpected = added.filter((u) => !danmakuUUIDs.has(u));
  check(`UUID 集合与 HEAD 一致（now ${now.size} / HEAD ${head.size}；仅放行弹幕 2 文件 + Layout 1 文件）`,
    unexpected.length === 0 && removed.length === 0,
    unexpected.length || removed.length ? `多：${unexpected.join(',')} 少：${removed.join(',')}` : '');
}

/* ===== ⑩ fixture 的字段值（让主控方逐条核时不用自己数） ===== */
say('\n⑩ fixture 字段值');
for (const id of ['seed-series-1', 'seed-movie-1', 'seed-movie-2']) {
  check('片单里有固定 id ' + id, seedCode.includes(`id: "${id}"`));
}
check('剧集 1 季 8 集', /seasons: \[\["n": 1, "eps": 8\]\]/.test(seedCode));
check('更新提示 latest 8 / seen 7',
  /latest: 8/.test(seedCode) && /\["seed-series-1": 7\]/.test(seedCode));
const hotIds = [...seedCode.matchAll(/DoubanClient\.HotItem\(id: "seed-hot-([mt]\d)"/g)].map((m) => m[1]);
check('热门池 16 条（movie 8 / tv 8）', hotIds.length === 16 && hotIds.filter((x) => x[0] === 'm').length === 8,
  `实际 ${hotIds.length}`);
check('热门条目的 cover / coverSmall 一律空串（走首字占位块，不依赖网络）',
  (seedCode.match(/cover: "", coverSmall: ""/g) || []).length === 16);
const rates = [...seedCode.matchAll(/rate: "([\d.]+)"/g)].map((m) => Number(m[1]));
check('热门条目评分都过 7.5 线（和线上过滤同口径）', rates.length === 16 && rates.every((r) => r >= 7.5));
const covers = [...seedCode.matchAll(/cover: "(img\/[^"]+)"/g)].map((m) => m[1]);
check('片单 3 条的本地封面都在 AppData 里（离线可渲染）',
  covers.length === 3 && covers.every((c) => fs.existsSync(path.join(ROOT, 'AppData', c))), covers.join(', '));
check('打卡快照写的是 mcu_* 的 storageKey 形状（不是新建 mcu 存储键）',
  /"mcu_movies_v1": \["seed-movie-2": ts\]/.test(seedCode)
  && /"mcu_endgame_v1": \["endgame-encore": ts, "wandavision": ts\]/.test(seedCode)
  && /"mcu_uitest_v1": \["endgame-encore": ts\]/.test(seedCode));

say('');
say(bad ? `✗ 有 ${bad} 项失败` : '✓ UI 截图数据 seed 的门控 / 副作用 / 接线全部核过');
process.exit(bad ? 1 : 0);