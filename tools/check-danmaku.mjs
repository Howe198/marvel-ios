/* 在线弹幕（2026-12-19）自测。
 *
 * 本机没有 Swift 工具链，这里做两件事：
 *   1. 静态核对：不内置 API 地址 / match 构造 / comment 解析 / 绑定优先 / 失败缓存 /
 *      换地址清缓存 / 只存本机（不进 Archive）/ 播放器接线；
 *   2. 用与 Swift 同一套规则的 JS 镜像跑合成夹具（tools/fixtures/danmaku-*.json），
 *      把文件名、comment 解析、绑定 / 匹配缓存、轨道调度与同屏上限钉住。
 *
 * 全部假数据：example.test / 假番名 / 假 episodeId。
 * 用法：node tools/check-danmaku.mjs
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

const danmaku = read('MarvelChecklist/VodDanmaku.swift');
const danmakuView = read('MarvelChecklist/VodDanmakuView.swift');
const play = read('MarvelChecklist/VodPlayback.swift');
const mine = read('MarvelChecklist/MineView.swift');
const archive = read('MarvelChecklist/Archive.swift');
const pbx = read('MarvelChecklist.xcodeproj/project.pbxproj');

const commentsFixture = JSON.parse(read('tools/fixtures/danmaku-comments-2026-12-19.json'));
const matchFixture = JSON.parse(read('tools/fixtures/danmaku-match-2026-12-19.json'));
const searchFixture = JSON.parse(read('tools/fixtures/danmaku-search-2026-12-19.json'));

// ---- 与 Swift 同规则镜像 ----

function makeFileName(title, year, season, episode) {
  const t = String(title || '').trim();
  if (episode !== null && episode !== undefined) {
    const s = Math.max(1, season || 1);
    const e = Math.max(1, episode);
    return `${t} S${String(s).padStart(2, '0')}E${String(e).padStart(2, '0')}`;
  }
  if (year) return `${t} (${year})`;
  return t;
}

function parseComments(resp) {
  const out = [];
  (resp.comments || []).forEach((item, idx) => {
    if (typeof item.p !== 'string' || typeof item.m !== 'string') return;
    const parts = item.p.split(',');
    if (parts.length < 3) return;
    const time = Number(parts[0]);
    const mode = parseInt(parts[1], 10);
    if (!Number.isFinite(time) || time < 0 || !Number.isFinite(mode)) return;
    const color = Number(parts[2]) >>> 0;
    const text = item.m.replace(/\/n/g, ' ').replace(/\n/g, ' ').trim();
    if (!text) return;
    out.push({
      id: item.cid != null ? String(item.cid) : `c${idx}`,
      time, mode, color, text,
    });
  });
  return out.sort((a, b) => a.time - b.time);
}

const normTitle = (t) => String(t || '').trim().toLowerCase();
const matchKey = (server, title, year, season, episode) =>
  `${server}|${normTitle(title)}|${year || 0}|${season || 0}|${episode || 0}`;
const bindingKey = (server, title, episode) =>
  `${server}|${normTitle(title)}|${episode || 0}`;

// ---- A. 红线 ----

say('A. 红线：不内置 API 地址 / 只看不发 / 只存本机');
check('代码里没有真实弹弹play 域名', !/dandanplay\.com/i.test(danmaku + danmakuView));
check('没有内置 token / 发送接口',
  !/api\/v2\/send/i.test(danmaku) && !/["']Bearer\s+[A-Za-z0-9]{8,}/.test(danmaku));
check('服务地址由设置页输入（settings 有 apiURL）',
  danmaku.includes('var apiURL: String = ""') && danmaku.includes('normalizedServer'));
check('弹幕设置键只存本机，不进存档',
  danmaku.includes('vod_danmaku_settings_v1') && !/danmaku/i.test(archive));
check('注释里写明只存本机 / 不随存档导出',
  danmaku.includes('不随存档导出') || danmakuView.includes('不随存档导出'));

// ---- B. 匹配 / 解析 ----

say('\nB. match 构造 / comment 解析 / 搜索');
check('三个接口路径都在', danmaku.includes('"/api/v2/match"')
  && danmaku.includes('"/api/v2/search/episodes"') && danmaku.includes('"/api/v2/comment/'));
check('POST match 用 fileNameOnly + 片名/集数文件名',
  danmaku.includes('"matchMode": "fileNameOnly"')
  && danmaku.includes('static func makeFileName(title: String, year: Int?, season: Int?, episode: Int?) -> String'));
check('match body 带 fileName / fileSize / videoDuration',
  danmaku.includes('"fileName": name') && danmaku.includes('"fileSize": 0')
  && danmaku.includes('"videoDuration": 0'));
check('电影文件名带年份', makeFileName('假电影', 2024, null, null) === '假电影 (2024)');
check('剧集文件名带 SxxExx',
  makeFileName('假剧集', null, 2, 3) === '假剧集 S02E03'
  && makeFileName('假剧集', 2020, null, 5) === '假剧集 S01E05');
check('没有集数也没有年份时只给片名', makeFileName('假短片', null, null, null) === '假短片');

const parsed = parseComments(commentsFixture);
check('comment 解析：坏 p / 空 m 被跳过（6 → 4）', parsed.length === 4, `actual=${parsed.length}`);
check('comment 按时间升序', parsed.map((x) => x.time).join(',') === '1.5,2,3.25,9');
check('mode / 颜色 / cid 解析正确',
  parsed[1].mode === 5 && parsed[1].color === 16711680 && parsed[1].id === '102');
check('/n 换成空格', parsed[1].text === '顶部弹幕 第二行');
check('comment id 稳定（cid 优先）', parsed[0].id === '101');

const searchOptions = (searchFixture.animes || []).flatMap((a) =>
  (a.episodes || []).filter((e) => e.episodeId > 0)
    .map((e) => ({ episodeId: e.episodeId, animeTitle: a.animeTitle, episodeTitle: e.episodeTitle })));
check('search/episodes 拍平出 2 个可绑定项', searchOptions.length === 2);
check('match 响应取第一条 episodeId',
  matchFixture.isMatched === true && matchFixture.matches[0].episodeId === 1001);

// ---- C. 缓存 / 绑定优先 / 失败不重试 ----

say('\nC. 绑定优先 / 匹配缓存 / 失败不重试 / 换地址清缓存');
check('控制器里绑定先于匹配缓存、再先于自动匹配',
  (() => {
    const a = danmakuView.indexOf('store.binding(title:');
    const b = danmakuView.indexOf('store.match(for:');
    const c = danmakuView.indexOf('VodDanmakuAPI.match(');
    return a >= 0 && b > a && c > b;
  })());
check('绑定 key 不含年份 / 季（手动搜索拿不到），自动匹配 key 含年份 / 季',
  bindingKey('https://d.example.test', '假番剧', 2) === bindingKey('https://d.example.test', '假番剧', 2)
  && bindingKey('https://d.example.test', '假番剧', 2) !== bindingKey('https://d.example.test', '假番剧', 3)
  && matchKey('https://d.example.test', '假番剧', 2020, 1, 2)
     !== matchKey('https://d.example.test', '假番剧', 2021, 1, 2));

function planLoad({ binding, cached, apiAvailable = true }) {
  if (binding) return { source: 'binding', api: false };
  if (cached) return { source: cached.episodeId ? 'cache' : 'miss', api: false };
  if (!apiAvailable) return { source: 'none', api: false };
  return { source: 'api', api: true };
}
check('绑定优先于匹配缓存',
  planLoad({ binding: { episodeId: 7 }, cached: { episodeId: 1001 } }).source === 'binding');
check('匹配缓存命中不再打接口',
  planLoad({ cached: { episodeId: 1001 } }).api === false);
check('失败缓存命中不再打接口（不再重试）',
  planLoad({ cached: { episodeId: null, failed: true } }).source === 'miss');

const store = { matches: {}, bindings: {}, commentsCleared: false };
function loadOnce(key, apiResult) {
  if (store.matches[key]) return { api: false, ok: !!store.matches[key].episodeId };
  if (apiResult === 'fail') {
    store.matches[key] = { episodeId: null, failed: true };
    return { api: true, ok: false };
  }
  store.matches[key] = { episodeId: apiResult, failed: false };
  return { api: true, ok: true };
}
const keyA = matchKey('https://d.example.test', '假番剧', null, 1, 2);
const first = loadOnce(keyA, 'fail');
const second = loadOnce(keyA, 'fail');
check('第一次匹配失败会落缓存，第二次不再打接口',
  first.api === true && second.api === false && second.ok === false);
function switchServer(newServer) {
  store.matches = {};
  store.bindings = {};
  store.commentsCleared = true;
  return newServer;
}
switchServer('https://d2.example.test');
check('换地址清失败缓存 / 绑定 / 本地弹幕',
  Object.keys(store.matches).length === 0 && Object.keys(store.bindings).length === 0
  && store.commentsCleared === true);
check('Swift 侧换地址确实走 resetServerScopedCaches',
  /if serverChanged \{ resetServerScopedCaches\(\) \}/.test(danmaku)
  && danmaku.includes('defaults.removeObject(forKey: Self.matchStorageKey)')
  && danmaku.includes('VodDanmakuCommentCache.shared.clearAll()'));
check('comment 缓存 7 天 / 最多 64 份',
  danmaku.includes('7 * 24 * 3600') && danmaku.includes('maxEntries = 64'));

// ---- D. 轨道调度 / 同屏上限 ----

say('\nD. 轨道调度 / 同屏上限 / 暂停与拖动');
check('同屏上限 90 条', danmakuView.includes('maxSprites = 90'));
check('滚动轨要让出约半屏才复用',
  danmakuView.includes('scrollFree[idx] = clock + duration * 0.55'));
check('顶部 / 底部弹幕各用独立轨道',
  danmakuView.includes('c.mode == 5 ? topFree : bottomFree'));
check('暂停冻结、拖动 > 2 秒重新定位',
  danmakuView.includes('if diff > 2.0') && danmakuView.includes('hardSeek(to: position)'));

/* 与 Swift makeSprite 同规则的调度模拟：12 条轨、8 秒、同轨 4.4 秒后才复用 */
function schedule(comments, { tracks = 12, duration = 8, now = 0 } = {}) {
  const free = Array(tracks).fill(0);
  const spawned = [];
  for (const c of comments) {
    if (c.time > now) break;
    const idx = free.findIndex((f) => f <= now);
    if (idx < 0) continue;
    free[idx] = now + duration * 0.55;
    spawned.push({ id: c.id, lane: idx });
  }
  return { spawned, free, reuseAt: free[0] };
}
const burst = Array.from({ length: 40 }, (_, i) => ({ id: `b${i}`, time: 5 }));
const s1 = schedule(burst, { now: 5 });
check('同一时刻 40 条最多只放 12 条（一轨一条）', s1.spawned.length === 12);
check('12 条轨道不重复', new Set(s1.spawned.map((x) => x.lane)).size === 12);
check('同轨 4.4 秒后才复用', Math.abs(s1.reuseAt - 9.4) < 0.001);
const s2 = schedule([{ id: 'b0', time: 5 }, { id: 'late', time: 9.4 }], { now: 5 });
check('让出半屏前同轨不再放新弹幕', s2.spawned.length === 1);
const s3 = schedule([{ id: 'b0', time: 5 }, { id: 'late', time: 9.4 }], { now: 9.4 });
check('到达让出时刻后同轨恢复', s3.spawned.length === 2);

// ---- E. 播放器 / 设置页接线 ----

say('\nE. 播放器与设置页');
check('弹幕层在播放页里、不抢手势',
  play.includes('VodDanmakuLayer(engine: danmaku.engine')
  && danmakuView.includes('.allowsHitTesting(false)'));
check('底部控制条有弹幕开关（44pt 由 playerChip 保证）',
  play.includes('player-danmaku-toggle') && play.includes('playerChip(danmakuStore.settings.enabled ? "弹幕开" : "弹幕"'));
check('状态行显示已加载 / 未匹配 / 失败',
  danmaku.includes('已加载 \\(n) 条') && danmaku.includes('弹幕：未匹配') && danmaku.includes('弹幕：加载失败'));
check('播放器给弹幕报时间 + 拖动通知',
  play.includes('var onTime: ((Double, Bool) -> Void)?')
  && play.includes('AVPlayerItem.timeJumpedNotification'));
check('设置页入口在「我的 → 点播源」卡片',
  mine.includes('VodDanmakuSettingsView()') && mine.includes('弹幕设置'));
check('设置项覆盖开关 / 透明度 / 字号 / 速度 / 区域 / 偏移',
  ['enabled', 'opacity', 'fontSize', 'speed', 'area', 'timeOffset']
    .every((k) => danmaku.includes(`var ${k}:`)));
check('项目文件已接入两个新文件',
  pbx.includes('VodDanmaku.swift in Sources') && pbx.includes('VodDanmakuView.swift in Sources'));

say('');
if (bad) {
  say(`✗ ${bad} 项不通过`);
  process.exit(1);
}
say('✓ 在线弹幕静态 / 夹具检查通过');
